"""Launch a real Pod Runtime and Executor with only bounded emptyDir storage."""

import asyncio
import base64
import copy
import json
from pathlib import Path
from typing import Any, cast
from uuid import uuid4

import pytest
import pytest_bazel
from google.protobuf.json_format import MessageToDict

from agentplane.controlplane.environments.api import environment_service_pb2
from agentplane.controlplane.session_dispatcher.runtime_proxy_metadata import ENVIRONMENT_UID_HEADER
from agentplane.env import config_pb2
from agentplane.env.api import executor_pb2, executor_pb2_grpc
from agentplane.grpc.calls import dial
from agentplane.proto import identity_pb2
from agentplane.system_tests.driver.cluster import Cluster
from agentplane.system_tests.driver.environment import ENVIRONMENT_RUNTIME_CONTAINER, POD_TEMPLATE
from agentplane.system_tests.driver.environment_cleanup import delete_environment
from agentplane.system_tests.driver.identity import LAUNCH_DEFAULT_POLICY_SETS, scenario_identity
from agentplane.system_tests.driver.native_platform import (
    NativePlatformClients,
    native_platform_clients,
    template_writer_client,
)
from agentplane.system_tests.driver.tls import service_svid_credentials
from agentplane.system_tests.driver.workload_registrations import live_registration

pytest_plugins = ("agentplane.system_tests.deployment.pytest_plugin",)

# gazelle:include_dep //agentplane/system_tests/deployment:pytest_plugin

SCRATCH_SIZE = "64Mi"
EPHEMERAL_REQUEST = "128Mi"
EPHEMERAL_LIMIT = "256Mi"
WORKSPACE = "/state/workspaces"


def _scratch_template_spec(base: dict[str, Any]) -> dict[str, Any]:
    spec = copy.deepcopy(base["spec"])
    spec.pop("workspaceVolume", None)
    spec["workspaceScratch"] = {"name": "workspace", "emptyDir": {"sizeLimit": SCRATCH_SIZE}}
    pod_spec = spec["pod"]["spec"]
    for container in pod_spec["containers"] + pod_spec.get("initContainers", []):
        resources = container.setdefault("resources", {})
        resources.setdefault("requests", {})["ephemeral-storage"] = EPHEMERAL_REQUEST
        resources.setdefault("limits", {})["ephemeral-storage"] = EPHEMERAL_LIMIT
    return cast(dict[str, Any], spec)


async def _run_marked_command(
    *,
    platform: NativePlatformClients,
    cluster: Cluster,
    target: identity_pb2.EnvironmentTarget,
    expected_identity_uid: str,
    incarnation_uid: str,
) -> tuple[bytes, bytes, int]:
    registration = await live_registration(cluster, target.name)
    assert registration.subject_identity_uid == expected_identity_uid
    assert registration.secret_name
    destination = identity_pb2.SandboxDestination(target=identity_pb2.EnvironmentTarget(uid=target.uid))
    scope = executor_pb2.ExecutionScope(destination=destination, expected_incarnation_uid=incarnation_uid)
    metadata = ((ENVIRONMENT_UID_HEADER, target.uid), ("x-agentplane-incarnation-uid", incarnation_uid))
    channel = dial(
        platform.control.control_target,
        channel_credentials=await service_svid_credentials(cluster, registration.secret_name),
        server_name=platform.control.server_name,
    )
    try:
        await asyncio.wait_for(channel.channel_ready(), timeout=15)
        executor = executor_pb2_grpc.ExecutorStub(channel)
        opened = executor.OpenSession(
            executor_pb2.OpenSessionRequest(scope=scope, request_id=uuid4().hex), metadata=metadata
        )
        first = cast(executor_pb2.OpenSessionResponse, await asyncio.wait_for(opened.read(), timeout=15))
        assert first.status.outcome == executor_pb2.ExecutionStatus.OUTCOME_COMPLETED, first.status
        assert first.execution_session_id
        process_id = uuid4().hex
        started = await executor.StartProcess(
            executor_pb2.StartProcessRequest(
                scope=scope,
                execution_session_id=first.execution_session_id,
                request_id=uuid4().hex,
                process_id=process_id,
                argv=[
                    "/bin/bash",
                    "-c",
                    "dd if=/dev/zero of=/state/workspaces/probe.bin bs=1M count=8 status=none; "
                    "printf 'stdout-marker:%s' \"$(stat -c %s /state/workspaces/probe.bin)\"; "
                    "printf stderr-marker >&2; exit 7",
                ],
                cwd=f"file://{WORKSPACE}",
            ),
            metadata=metadata,
            timeout=15,
        )
        assert started.status.outcome == executor_pb2.ExecutionStatus.OUTCOME_COMPLETED, started.status
        stdout, stderr = bytearray(), bytearray()
        after_seq = 0
        async with asyncio.timeout(30):
            while True:
                read = await executor.ReadProcess(
                    executor_pb2.ReadProcessRequest(
                        scope=scope,
                        execution_session_id=first.execution_session_id,
                        request_id=uuid4().hex,
                        process_id=process_id,
                        after_seq=after_seq,
                        max_bytes=4096,
                        wait_ms=1000,
                    ),
                    metadata=metadata,
                    timeout=5,
                )
                assert read.status.outcome == executor_pb2.ExecutionStatus.OUTCOME_COMPLETED, read.status
                for chunk in read.chunks:
                    (stdout if chunk.stream == "stdout" else stderr).extend(chunk.data)
                after_seq = read.next_seq - 1 if read.next_seq else 0
                if read.exited:
                    assert read.HasField("exit_code")
                    return bytes(stdout), bytes(stderr), read.exit_code
    finally:
        await channel.close()


@pytest.mark.asyncio
@pytest.mark.timeout(480)
async def test_scratch_only_pod_runs_executor_with_bounded_emptydir(cluster: Cluster) -> None:
    name = f"systest-scratch-{uuid4().hex[:8]}"
    template_name = f"{name}-template"
    async with native_platform_clients(cluster) as platform, template_writer_client(cluster) as templates:
        base = MessageToDict(await templates.get_template(POD_TEMPLATE))
        created_template = await templates.create_template(template_name, _scratch_template_spec(base))
        try:
            async with scenario_identity(cluster, name, list(LAUNCH_DEFAULT_POLICY_SETS)) as identity:
                target = await platform.environment.create_environment(
                    environment_service_pb2.CreateEnvironmentRequest(
                        name=name,
                        template=template_name,
                        acting_identity_uid=identity["uid"],
                        attachments=environment_service_pb2.VolumeAttachments(),
                    )
                )
                try:
                    await platform.ready_runner(target)
                    view = await platform.environment.get_environment(target)
                    incarnation_uid = view.observed_state.runtime_incarnation_uid
                    assert incarnation_uid
                    pod = await cluster.get_object("pod", target.name)
                    assert pod["metadata"]["uid"] == incarnation_uid
                    volumes = pod["spec"]["volumes"]
                    assert all("persistentVolumeClaim" not in volume for volume in volumes), volumes
                    workspace = next(volume for volume in volumes if volume["name"] == "workspace")
                    assert workspace["emptyDir"]["sizeLimit"] == SCRATCH_SIZE
                    for container in pod["spec"]["containers"]:
                        assert container["resources"]["requests"]["ephemeral-storage"] == EPHEMERAL_REQUEST
                        assert container["resources"]["limits"]["ephemeral-storage"] == EPHEMERAL_LIMIT

                    launch_b64 = await cluster.exec(
                        target.name,
                        "sh",
                        "-ec",
                        "base64 /run/agentplane/sandbox/launch.pb",
                        container=ENVIRONMENT_RUNTIME_CONTAINER,
                    )
                    launch = config_pb2.Launch.FromString(base64.b64decode(launch_b64))
                    assert not launch.harness_store_uid
                    assert launch.workspace.sandbox.uid == target.uid
                    assert launch.workspace.scratch
                    assert not launch.workspace.volume_uid

                    stdout, stderr, exit_code = await _run_marked_command(
                        platform=platform,
                        cluster=cluster,
                        target=target,
                        expected_identity_uid=identity["uid"],
                        incarnation_uid=incarnation_uid,
                    )
                    assert stdout == f"stdout-marker:{8 * 1024 * 1024}".encode()
                    assert stderr == b"stderr-marker"
                    assert exit_code == 7
                    # K3s runs in the test VM. Confirm the actual backing file before checking its removal.
                    scratch = Path(f"/var/lib/kubelet/pods/{incarnation_uid}/volumes/kubernetes.io~empty-dir/workspace")
                    assert (await asyncio.to_thread((scratch / "probe.bin").stat)).st_size == 8 * 1024 * 1024
                finally:
                    await delete_environment(platform.environment, target)
                async with asyncio.timeout(45):
                    while True:
                        if not await asyncio.to_thread(scratch.exists):
                            break
                        await asyncio.sleep(0.25)
                pods = json.loads(await cluster.kubectl("get", "pods", "-o", "json"))["items"]
                assert all(pod["metadata"]["name"] != target.name for pod in pods)
                claims = json.loads(await cluster.kubectl("get", "pvc", "-o", "json"))["items"]
                assert all(
                    claim["metadata"]["name"] not in {f"{target.name}-state", f"{target.name}-workspace"}
                    for claim in claims
                )
        finally:
            await templates.delete_template(created_template)


@pytest.mark.parametrize(("path", "size_mib", "cause"), [("/scratch", 80, "workspace"), ("/tmp", 272, EPHEMERAL_LIMIT)])
@pytest.mark.asyncio
@pytest.mark.timeout(240)
async def test_kubelet_disk_limits(cluster: Cluster, path: str, size_mib: int, cause: str) -> None:
    """Use a standalone Pod so the controller can't replace it before we observe eviction."""
    async with template_writer_client(cluster) as templates:
        base = MessageToDict(await templates.get_template(POD_TEMPLATE))
    spec = _scratch_template_spec(base)
    runtime = next(c for c in spec["pod"]["spec"]["containers"] if c["name"] == ENVIRONMENT_RUNTIME_CONTAINER)
    name = f"disk-probe-{uuid4().hex[:8]}"
    pod = {
        "apiVersion": "v1",
        "kind": "Pod",
        "metadata": {"name": name},
        "spec": {
            "restartPolicy": "Never",
            "automountServiceAccountToken": False,
            "containers": [
                {
                    "name": "writer",
                    "image": runtime["image"],
                    "imagePullPolicy": "Never",
                    "resources": runtime["resources"],
                    "command": ["/bin/bash", "-ec", "sleep 210"],
                    "volumeMounts": [{"name": "workspace", "mountPath": "/scratch"}],
                }
            ],
            "volumes": [spec["workspaceScratch"]],
        },
    }
    await cluster.kubectl("create", "-f", "-", body=pod)
    try:
        await cluster.kubectl("wait", "--for=condition=Ready", f"pod/{name}", "--timeout=45s")
        filename = f"{path}/over-limit"
        written = await cluster.exec(
            name,
            "/bin/bash",
            "-ec",
            f"dd if=/dev/zero of={filename} bs=1M count={size_mib} status=none; stat -c %s {filename}",
        )
        assert int(written) == size_mib * 1024 * 1024
        await cluster.kubectl("wait", "--for=jsonpath={.status.phase}=Failed", f"pod/{name}", "--timeout=150s")
        status = (await cluster.get_object("pod", name))["status"]
        assert status["reason"] == "Evicted", status
        assert cause in status["message"], status
    finally:
        await cluster.kubectl("delete", "pod", name, "--timeout=30s")


if __name__ == "__main__":
    pytest_bazel.main()
