import { toJson } from "@bufbuild/protobuf";
import { timestampDate } from "@bufbuild/protobuf/wkt";
import { Box, Button, Group, Stack, Table, Text, Tooltip } from "@mantine/core";
import { type JSX, useEffect, useId, useState } from "react";

import { TargetSchema, type Credential, type Target } from "../../../egress/api/rules/egress_rules_pb";
import { RuleSchema } from "../../../policy/api/v1alpha1/policy_types_pb";
import type { PolicyBinding, PolicySet } from "../../../policy/v1/policy_service_pb";
import { CodeBlock } from "../../../../util/frontend/code_block";
import { MarkGlyph } from "../ui/mark_glyph";
import { BINDING_STATE_MARKS } from "../ui/status_mark";
import { TimeAgo } from "../ui/time_ago";
import { useCredentialMetadata } from "../egress/credential_watch";
import { IDENTITY_UID_LABEL } from "./metadata";
import { bindingState, matchesPolicySetVersion } from "./state";

export const BINDING_GRANT_HELP =
  "Valid sets can still grant access when another set is missing or invalid. Egress diagnostics describe catalog rules; check your proxy for actual access.";

function provenance(binding: PolicyBinding): "git" | "sandbox" | "sandboxGrant" | "identity" | "operator" {
  if ("kustomize.toolkit.fluxcd.io/name" in binding.labels) return "git";
  if (binding.ownerReferences.some((owner) => owner.kind === "Sandbox")) {
    return binding.ownerReferences.some((owner) => owner.controller && owner.kind === "Sandbox")
      ? "sandbox"
      : "sandboxGrant";
  }
  return binding.labels[IDENTITY_UID_LABEL] ? "identity" : "operator";
}
const PROVENANCE = {
  git: "from git",
  sandbox: "Sandbox",
  sandboxGrant: "Sandbox grant",
  identity: "identity's own",
  operator: "operator",
} as const;
const NOT_REVOCABLE = {
  git: "Applied by Flux: remove it in the repository, or the next reconcile applies it again.",
  sandbox: "Kept equal to the Sandbox's policy sets by its controller, which would recreate it.",
  identity: "Owned by its identity, and deleted with it.",
} as const;

function targetLabel(target: Target): string {
  const value = toJson(TargetSchema, target);
  if (value === null || typeof value !== "object" || Array.isArray(value)) return "unknown target";
  const method =
    typeof value.method === "string"
      ? value.method
          .replace(/^METHOD_/, "")
          .toLowerCase()
          .replaceAll("_", " ")
      : "unknown method";
  return [method, value.header, value.field, value.scheme]
    .filter((part) => typeof part === "string" && part)
    .join(" · ");
}

export function PolicySetRules({
  policySet,
  credentials,
  egressLabel,
}: {
  policySet: PolicySet;
  credentials: ReadonlyMap<string, Credential> | null;
  egressLabel: (index: number) => string;
}): JSX.Element {
  return (
    <Stack gap={4}>
      <Text size="sm" fw={600}>
        {policySet.identity?.name}{" "}
        <Text span size="xs" c="dimmed">
          generation {String(policySet.generation)}
        </Text>
      </Text>
      {(policySet.spec?.rules ?? []).map((rule, index) => (
        <Stack key={index} gap={2} pl="sm">
          <Text size="xs" c="dimmed">
            rules[{index}] · {rule.type}
            {rule.type === "egress" && ` · ${egressLabel(index)}`}
          </Text>
          {rule.type === "egress" ? (
            <Text size="sm" style={{ overflowWrap: "anywhere" }}>
              {rule.hosts.join(", ")} · {rule.methods.length ? rule.methods.join(" ") : "any method"} ·{" "}
              {rule.paths.length ? rule.paths.join(", ") : "any path"}
              {rule.credentialRef
                ? (() => {
                    const credential = credentials?.get(rule.credentialRef.name);
                    return credential
                      ? ` · credential ${credential.name}: ${credential.description} · ${credential.targets.map(targetLabel).join(", ")}`
                      : ` · credential ${rule.credentialRef.name}: ${credentials ? "not found" : "details unavailable"}`;
                  })()
                : " · no credential"}
            </Text>
          ) : (
            <CodeBlock text={JSON.stringify(toJson(RuleSchema, rule))} language="json" />
          )}
        </Stack>
      ))}
    </Stack>
  );
}

function asRecord(value: unknown): Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : {};
}

function stringValue(value: unknown): string | undefined {
  return typeof value === "string" ? value : undefined;
}

function stringValues(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((item): item is string => typeof item === "string") : [];
}

function previewItems(items: string[], limit = 2): string {
  const visible = items.slice(0, limit).join(", ");
  const hidden = items.length - limit;
  return hidden > 0 ? `${visible}, +${hidden} more` : visible || "none";
}

function actionPolicyScope(value: unknown): string {
  const policy = asRecord(value);
  const type = stringValue(policy.type) ?? "unknown action policy";
  if (type === "exact_actions" || type === "argument_schema") {
    const groups = Object.entries(asRecord(policy.actions)).map(
      ([group, actions]) => `${group}: ${previewItems(stringValues(actions))}`
    );
    return [type, ...groups.slice(0, 2), ...(groups.length > 2 ? [`+${groups.length - 2} more groups`] : [])].join(
      " · "
    );
  }
  if (type === "github_repository") return `${type} · ${policy.owner ?? "?"}/${policy.repository ?? "?"}`;
  if (type === "github_public_repository") return "public GitHub repositories";
  if (type === "home_assistant_entity_control") {
    const entities = Object.entries(asRecord(policy.entities)).map(
      ([entity, services]) => `${entity}: ${previewItems(stringValues(services))}`
    );
    return `Home Assistant · ${previewItems(entities)}`;
  }
  return type;
}

function ruleScope(ruleType: string, value: Record<string, unknown>): string {
  if (ruleType === "egress") {
    const hosts = previewItems(stringValues(value.hosts));
    const methods = stringValues(value.methods);
    const paths = stringValues(value.paths);
    const credential = stringValue(asRecord(value.credentialRef).name);
    return [
      `hosts ${hosts}`,
      methods.length ? methods.join(", ") : "any method",
      paths.length ? `paths ${previewItems(paths)}` : "any path",
      ...(credential ? [`credential ${credential}`] : []),
      ...(value.clusterInternal === true ? ["cluster internal"] : []),
    ].join(" · ");
  }
  if (ruleType === "action_auto_approve") return actionPolicyScope(value.policy);
  if (ruleType === "kubernetes_role_binding") {
    const role = asRecord(value.role);
    return `${role.kind ?? "Role"} ${role.name ?? "?"} · namespaces ${previewItems(stringValues(value.namespaces))}`;
  }
  if (ruleType === "kubernetes_cluster_role_binding") return `ClusterRole ${stringValue(value.clusterRole) ?? "?"}`;
  if (ruleType === "gitSmartHttp") {
    const git = asRecord(value.gitSmartHttp);
    const pushes = stringValues(
      Array.isArray(git.push)
        ? git.push.map((item) => {
            const push = asRecord(item);
            return `${stringValue(push.refs) ?? "?"} (${previewItems(stringValues(push.operations))})`;
          })
        : []
    );
    return [stringValue(git.repositoryUrl), ...(git.fetch === true ? ["fetch"] : []), ...pushes]
      .filter(Boolean)
      .join(" · ");
  }
  if (ruleType === "githubApi") {
    const github = asRecord(value.githubApi);
    const pullRequests = asRecord(github.pullRequests);
    const operations = [
      ...(pullRequests.read === true ? ["read"] : []),
      ...(pullRequests.create
        ? [`create from ${previewItems(stringValues(asRecord(pullRequests.create).headRefs))}`]
        : []),
      ...(pullRequests.edit ? [`edit by ${asRecord(pullRequests.edit).author ?? "?"}`] : []),
      ...(pullRequests.close ? [`close by ${asRecord(pullRequests.close).author ?? "?"}`] : []),
    ];
    return [stringValue(github.repository), `pull requests ${previewItems(operations, 3)}`].filter(Boolean).join(" · ");
  }
  if (ruleType === "session_inbox_access") {
    const targets = asRecord(value.targets);
    const sandboxes = stringValues(
      Array.isArray(targets.sandboxes) ? targets.sandboxes.map((item) => stringValue(asRecord(item).name)) : []
    );
    const scope = [
      ...(targets.allSandboxes === true ? ["all Sandboxes"] : []),
      ...(sandboxes.length ? [`Sandboxes ${previewItems(sandboxes)}`] : []),
      ...(stringValues(targets.inboxTags).length
        ? [`inbox tags ${previewItems(stringValues(targets.inboxTags))}`]
        : []),
    ];
    return [`operations ${previewItems(stringValues(value.operations))}`, ...scope].join(" · ");
  }
  if (ruleType === "environment") {
    const selectors = Array.isArray(value.environments)
      ? value.environments.map((item) => {
          const selector = asRecord(item);
          const sandbox = asRecord(selector.sandbox);
          const identity = asRecord(selector.boundIdentity);
          if (stringValue(sandbox.name)) return `Sandbox ${stringValue(sandbox.name)}`;
          return `Identity ${identity.self === true ? "self" : (stringValue(identity.name) ?? "?")}`;
        })
      : [];
    return `operations ${previewItems(stringValues(value.operations))} · ${previewItems(selectors)}`;
  }
  return "scope details unavailable";
}

function previewRule(policySet: PolicySet, index: number): string {
  const rule = policySet.spec?.rules[index];
  if (!rule) return "";
  const value = toJson(RuleSchema, rule) as Record<string, unknown>;
  const preview = `rules[${index}] · ${rule.type} · ${ruleScope(rule.type, value)}`;
  return preview.length > 180 ? `${preview.slice(0, 160)}… (truncated)` : preview;
}

export function PolicySetPreview({ policySet }: { policySet: PolicySet }): JSX.Element {
  const rules = policySet.spec?.rules ?? [];
  return (
    <Stack gap={2}>
      <Text size="sm" fw={600}>
        {policySet.identity?.name} · {rules.length} {rules.length === 1 ? "rule" : "rules"}
      </Text>
      {rules.slice(0, 2).map((_rule, index) => (
        <Text key={index} size="xs" style={{ overflowWrap: "anywhere" }}>
          {previewRule(policySet, index)}
        </Text>
      ))}
      {rules.length > 2 && (
        <Text size="xs" c="dimmed">
          and {rules.length - 2} more rules
        </Text>
      )}
      {rules.length === 0 && (
        <Text size="xs" c="dimmed">
          No rules are available in this PolicySet.
        </Text>
      )}
    </Stack>
  );
}

export function BindingsTable({
  bindings,
  policySets,
  onRevoke,
  subjectKind,
}: {
  bindings: PolicyBinding[];
  policySets: PolicySet[];
  onRevoke: ((binding: PolicyBinding) => void) | null;
  /** What the table's bindings name, for its empty state. */
  subjectKind: "ServiceAccount" | "identity";
}): JSX.Element {
  const tableId = useId();
  const [openSet, setOpenSet] = useState<{ bindingUid: string; policySetName: string } | null>(null);
  const credentials = useCredentialMetadata();
  useEffect(() => {
    if (!openSet) return;
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopImmediatePropagation();
        setOpenSet(null);
      }
    };
    document.addEventListener("keydown", closeOnEscape, true);
    return () => document.removeEventListener("keydown", closeOnEscape, true);
  }, [openSet]);
  const sets = new Map(policySets.map((set) => [set.identity?.name ?? "", set]));
  function toggle(bindingUid: string, policySetName: string): void {
    setOpenSet((current) =>
      current?.bindingUid === bindingUid && current.policySetName === policySetName
        ? null
        : { bindingUid, policySetName }
    );
  }
  const columns = onRevoke === null ? 5 : 6;
  return (
    <Table>
      <Table.Thead>
        <Table.Tr>
          <Table.Th />
          <Table.Th>Binding</Table.Th>
          <Table.Th visibleFrom="sm">Provenance</Table.Th>
          <Table.Th visibleFrom="sm">Expires</Table.Th>
          <Table.Th visibleFrom="sm">Policy sets</Table.Th>
          {onRevoke && <Table.Th />}
        </Table.Tr>
      </Table.Thead>
      <Table.Tbody>
        {bindings.length === 0 && (
          <Table.Tr>
            <Table.Td colSpan={columns}>
              <Text size="sm" c="dimmed">
                No binding names this {subjectKind}.
              </Text>
            </Table.Td>
          </Table.Tr>
        )}
        {bindings.flatMap((binding) => {
          const name = binding.identity?.name ?? "";
          const bindingUid = binding.identity?.uid ?? name;
          const source = provenance(binding);
          const state = bindingState(binding, sets);
          const diagnostics = binding.egressDiagnostics;
          const expires = binding.spec?.expiresAt;
          const expiresAt = expires ? timestampDate(expires) : null;
          const references = binding.spec?.policySets ?? [];
          const labels = (
            <Group gap={4} wrap="wrap">
              {references.map((reference) => {
                const set = sets.get(reference);
                const missingSet = !set && (diagnostics ? diagnostics.missingSets.includes(reference) : true);
                const invalidSet = diagnostics?.invalidSets.find(
                  (entry) => entry.identity?.name === reference && matchesPolicySetVersion(entry, set)
                );
                const resolvedSet = diagnostics?.resolvedSets.find(
                  (entry) => entry.identity?.name === reference && matchesPolicySetVersion(entry, set)
                );
                const selected = openSet?.bindingUid === bindingUid && openSet.policySetName === reference;
                const detailsId = `${tableId}-${encodeURIComponent(name)}-${encodeURIComponent(reference)}`;
                const unavailable = !missingSet && !invalidSet && !resolvedSet;
                const label = (
                  <>
                    {reference}
                    {missingSet
                      ? " · missing"
                      : invalidSet
                        ? " · invalid for egress"
                        : unavailable
                          ? " · resolution unavailable"
                          : ""}
                  </>
                );
                return (
                  <Tooltip
                    key={reference}
                    label={
                      set ? (
                        <PolicySetPreview policySet={set} />
                      ) : missingSet ? (
                        `${reference}: missing PolicySet`
                      ) : (
                        `${reference}: rule details unavailable in the current PolicySet view.`
                      )
                    }
                    withArrow
                    multiline
                    w={340}
                    events={{ hover: true, focus: true, touch: false }}
                  >
                    <Button
                      size="compact-xs"
                      px={6}
                      variant="light"
                      color={missingSet || invalidSet ? "red" : undefined}
                      aria-expanded={selected}
                      aria-controls={selected ? detailsId : undefined}
                      onClick={() => toggle(bindingUid, reference)}
                    >
                      {label}
                    </Button>
                  </Tooltip>
                );
              })}
            </Group>
          );
          const subject = binding.spec?.subject;
          const rows = [
            <Table.Tr key={name}>
              <Table.Td>
                <Tooltip
                  label={
                    <Stack gap={2}>
                      <Text size="sm" fw={600}>
                        {state.title}
                      </Text>
                      {state.reasons.map((reason) => (
                        <Text key={reason} size="xs">
                          {reason}
                        </Text>
                      ))}
                    </Stack>
                  }
                  withArrow
                  multiline
                  w={320}
                >
                  <Box component="span" role="img" aria-label={state.title} tabIndex={0}>
                    <MarkGlyph mark={BINDING_STATE_MARKS[state.kind]} size="small" />
                  </Box>
                </Tooltip>
              </Table.Td>
              <Table.Td>
                <Tooltip
                  label={
                    subject?.identity ? `identity ${subject.identity.name}` : `${subject?.namespace}/${subject?.name}`
                  }
                  withArrow
                >
                  <Text size="sm" fw={600}>
                    {name}
                  </Text>
                </Tooltip>
                <Stack gap="xs" hiddenFrom="sm" mt="xs">
                  <Text size="xs" c="dimmed">
                    {PROVENANCE[source]} · expires {expiresAt ? <TimeAgo value={expiresAt} /> : "never"}
                  </Text>
                  {labels}
                </Stack>
              </Table.Td>
              <Table.Td visibleFrom="sm">
                <Text size="sm">{PROVENANCE[source]}</Text>
              </Table.Td>
              <Table.Td visibleFrom="sm">
                <Text size="sm" c={expiresAt && expiresAt.getTime() < Date.now() ? "red" : undefined}>
                  {expiresAt ? <TimeAgo value={expiresAt} /> : "never"}
                </Text>
              </Table.Td>
              <Table.Td visibleFrom="sm">{labels}</Table.Td>
              {onRevoke && (
                <Table.Td>
                  {source === "operator" || source === "sandboxGrant" ? (
                    <Button
                      size="compact-xs"
                      color="red"
                      variant="light"
                      aria-label={`Revoke ${binding.identity?.name}`}
                      onClick={() => onRevoke(binding)}
                    >
                      Revoke
                    </Button>
                  ) : (
                    <Tooltip label={NOT_REVOCABLE[source]}>
                      <Button size="compact-xs" data-disabled onClick={(event) => event.preventDefault()}>
                        Revoke
                      </Button>
                    </Tooltip>
                  )}
                </Table.Td>
              )}
            </Table.Tr>,
          ];
          if (openSet?.bindingUid === bindingUid && references.includes(openSet.policySetName))
            rows.push(
              <Table.Tr key={`${name}-rules`}>
                <Table.Td colSpan={columns}>
                  {(() => {
                    const reference = openSet.policySetName;
                    const set = sets.get(reference);
                    const missingSet = !set && (diagnostics ? diagnostics.missingSets.includes(reference) : true);
                    const refusal = diagnostics?.invalidSets.find(
                      (entry) => entry.identity?.name === reference && matchesPolicySetVersion(entry, set)
                    );
                    const resolved = diagnostics?.resolvedSets.find(
                      (entry) => entry.identity?.name === reference && matchesPolicySetVersion(entry, set)
                    );
                    let egressLabel: (index: number) => string;
                    if (refusal) {
                      egressLabel = () => "does not grant egress";
                    } else if (resolved) {
                      egressLabel = (index) =>
                        resolved.ruleIndices.includes(index) ? "resolves for egress" : "does not grant egress";
                    } else {
                      egressLabel = () => "resolution unavailable for this version";
                    }
                    return (
                      <Stack
                        id={`${tableId}-${encodeURIComponent(name)}-${encodeURIComponent(reference)}`}
                        role="region"
                        aria-label={`Rules for ${reference}`}
                        gap="sm"
                        style={{ userSelect: "text" }}
                      >
                        <Text size="xs" c="dimmed">
                          Egress catalog resolution does not verify credentials, proxy propagation, or access for a
                          particular request.
                        </Text>
                        {missingSet && (
                          <Text size="sm" c="red">
                            {reference}: missing PolicySet
                          </Text>
                        )}
                        {refusal && (
                          <Text size="sm" c="red">
                            {reference}: no egress rules resolve. {refusal.reason}
                          </Text>
                        )}
                        {set && <PolicySetRules policySet={set} credentials={credentials} egressLabel={egressLabel} />}
                        {!set && !missingSet && (
                          <Text size="sm" c="dimmed">
                            {reference}: rule details unavailable in the current PolicySet view.
                          </Text>
                        )}
                        {set && !refusal && !resolved && (
                          <Text size="sm" c="dimmed">
                            {reference}: resolution unavailable for this PolicySet version.
                          </Text>
                        )}
                      </Stack>
                    );
                  })()}
                </Table.Td>
              </Table.Tr>
            );
          return rows;
        })}
      </Table.Tbody>
    </Table>
  );
}
