"""Roll the egress and inference readers with a running fixture Sandbox and Session."""

import json
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from uuid import uuid4

import yaml

from agentplane.proto import session_pb2
from agentplane.system_tests.deployment.local_models import LOCAL_MODEL_MODELS
from agentplane.system_tests.driver.action_cli import CLI
from agentplane.system_tests.driver.cleanup_diagnostics import cleanup_without_masking
from agentplane.system_tests.driver.cluster import Cluster
from agentplane.system_tests.driver.identity import sandbox_identity
from agentplane.system_tests.driver.native_platform import NativePlatformClients
from agentplane.system_tests.driver.sandbox import ENVIRONMENT_RUNTIME_CONTAINER, Sandboxes
from agentplane.system_tests.driver.scripted_turn import drive_scripted_turn
from agentplane.system_tests.driver.scripted_upstream import ScriptedUpstream
from agentplane.system_tests.driver.session import Session
from agentplane.system_tests.driver.session_spec import environment_session_spec

# gazelle:include_dep @pypi//protobuf


@asynccontextmanager
async def _roll_settings(
    cluster: Cluster, deployment: str, config_map: str, filename: str, updates: dict[str, object]
) -> AsyncIterator[None]:
    original = json.loads(await cluster.kubectl("get", "configmap", config_map, "-o", "json"))["data"][filename]
    settings = yaml.safe_load(original)
    assert updates.keys().isdisjoint(settings), "this test needs the initial direct reader configuration"

    async def apply(content: str) -> None:
        await cluster.kubectl(
            "patch", "configmap", config_map, "--type=merge", "-p", json.dumps({"data": {filename: content}})
        )
        await cluster.kubectl("rollout", "restart", f"deployment/{deployment}")
        await cluster.kubectl("rollout", "status", f"deployment/{deployment}", "--timeout=120s")

    try:
        await apply(yaml.safe_dump(settings | updates))
        yield
    except BaseException as error:
        await cleanup_without_masking(error, lambda: apply(original))
        raise
    else:
        await apply(original)


async def live_session_continues_after_the_reader_roll(
    cluster: Cluster, platform: NativePlatformClients, create: Sandboxes, scripted: ScriptedUpstream
) -> None:
    # Stage the server and the exact reader roles before switching either client.
    async with _roll_settings(
        cluster,
        "policy-controller",
        "policy-controller-settings",
        "config.yaml",
        {"workload_reader_services": ["spiffe://agentplane/egress-proxy", "spiffe://agentplane/llm-ingress"]},
    ):
        view = await create(f"systest-workload-reader-{uuid4().hex[:8]}")
        pod = view.kubernetes_diagnostics.pod
        assert pod.name
        assert pod.uid
        subject = await sandbox_identity(cluster, view)
        harness = session_pb2.HARNESS_CODEX
        model = scripted.model(pod.name, harness)
        id_before = await cluster.kubectl(
            "get", "workloadcredential", view.target.name, "-o", "jsonpath={.status.credentialID}"
        )
        assert id_before

        session = await Session.create(
            platform.dispatcher,
            platform.history,
            session_id=uuid4(),
            identity=subject,
            spec=environment_session_spec(
                view.target.name,
                view.target.uid,
                harness=harness,
                model=LOCAL_MODEL_MODELS[harness].id,
                cwd="/state/work",
            ),
        )

        async def probe_workload_routes() -> None:
            async def cli(*args: str) -> object:
                return json.loads(
                    await cluster.exec(pod.name, CLI, "--json", *args, container=ENVIRONMENT_RUNTIME_CONTAINER)
                )

            rules = await cli("egress", "rules")
            assert isinstance(rules, dict)
            assert rules["identity"] == {"name": subject.name, "uid": subject.uid}
            await cluster.exec(pod.name, CLI, "actions", "list", container=ENVIRONMENT_RUNTIME_CONTAINER)
            sessions = await cli("session-dispatcher", "list")
            assert isinstance(sessions, dict)
            (current,) = [row for row in sessions["sessions"] if row["sessionId"] == str(session.session_id)]
            assert current["identity"] == {"name": subject.name, "uid": subject.uid}

        await probe_workload_routes()
        await drive_scripted_turn(
            session,
            command_id="before-reader-roll",
            prompt="Record one marker in the workspace.",
            model=model,
            shell_command="printf 'once\\n' >> reader-roll-marker",
            shell_call_id="write-marker",
            response="Recorded the marker.",
        )
        prefix = await platform.history.read_session_events(str(session.session_id), limit=1000)

        choose_policy = {"resolve_workloads_via_policy_service": True}
        async with (
            _roll_settings(cluster, "egress", "egress-go-settings", "settings.yaml", choose_policy),
            _roll_settings(cluster, "llm-ingress", "llm-ingress-settings", "settings.yaml", choose_policy),
        ):
            current = await platform.environment.get_environment(view.target)
            assert current.kubernetes_diagnostics.pod.uid == pod.uid
            assert id_before == await cluster.kubectl(
                "get", "workloadcredential", view.target.name, "-o", "jsonpath={.status.credentialID}"
            )
            await probe_workload_routes()
            turn, _ = await drive_scripted_turn(
                session,
                command_id="after-reader-roll",
                prompt="Read the marker after the rollout.",
                model=model,
                shell_command="test $(wc -l < reader-roll-marker) -eq 1 && cat reader-roll-marker",
                shell_call_id="read-marker",
                response="Read the marker.",
            )
            assert turn.input_confirmed
            assert turn.tool_outputs[-1].strip() == "once"
            await session.assert_completed_summary()

            retained = await platform.history.read_session_events(str(session.session_id), limit=1000)
            assert list(retained.entries[: len(prefix.entries)]) == list(prefix.entries)
            admitted = [
                row.event.command_admitted.command.command_id
                for row in retained.entries
                if row.event.HasField("command_admitted")
                and row.event.command_admitted.command.HasField("submit_input")
            ]
            assert admitted == ["before-reader-roll", "after-reader-roll"]
