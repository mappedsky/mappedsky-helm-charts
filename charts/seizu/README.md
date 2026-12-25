# Seizu Helm Chart

This chart deploys [Seizu](https://github.com/mappedsky/seizu), a React and Python frontend for Neo4j security graph data.

Chart `0.11.0` tracks Seizu `7.0.0`.

## Install

```sh
helm install seizu ./charts/seizu \
  --set seizu.neo4j.uri=bolt://neo4j.default.svc.cluster.local:7687 \
  --set seizu.reportStore.sqlDatabaseUrl=postgresql://postgres.default.svc.cluster.local:5432/seizu \
  --set secrets.data.sqlDatabaseUser=seizu \
  --set secrets.data.sqlDatabasePassword=<password>
```

## Configuration Notes

Seizu needs these external dependencies:

- A reachable Neo4j database. This chart does not deploy Neo4j.
- **PostgreSQL.** Seizu stores every application record there and has no other backend. Set `seizu.reportStore.sqlDatabaseUrl` without credentials, and supply `secrets.data.sqlDatabaseUser` / `secrets.data.sqlDatabasePassword`. A second database for LangGraph chat checkpoints (`seizu.chat.checkpoint.databaseUrl`) is recommended whenever chat is enabled, so its migrations, retention and backups stay independent.
- **A Temporal server**, for anything beyond a read-only web deployment. This chart does not deploy Temporal; point `seizu.temporal.address` at one and set `temporalWorker.enabled=true`.

**Authentication is required by default** (`seizu.auth.developmentOnlyRequireAuth: true`, matching Seizu's own default). A working install therefore also needs:

- A login path: `seizu.auth.jwksUrl` for bearer-JWT clients, and/or `seizu.auth.oidcAuthority` + `seizu.auth.oidcClientId` (+ `secrets.data.oidcClientSecret`) for the browser flow.
- `secrets.data.reportQuerySigningSecret` (`openssl rand -hex 64`) and `secrets.data.sessionTokenEncryptionKey` (`openssl rand -base64 32`), or `seizu.encryption.sessionTokenKmsKeyId` in place of the second. Seizu reads both lazily, so a pod missing them starts healthy and fails on the first request that needs them — the chart's install notes warn when they are empty.

Despite its name, `developmentOnlyRequireAuth` is the production setting: the `developmentOnly` prefix means only a development deployment should turn it *off*. Setting it `false` disables authentication entirely and serves every request as `seizu.auth.developmentOnlyAuthUserEmail`.

`secrets.extraData` writes arbitrary keys into the same Secret verbatim, for credentials the chart has no named field for (external MCP proxy tokens, scheduled-query action module credentials, cloud SDK keys).

## Values-file type hazards

Seizu reads every setting through `int_env()` / `float_env()` / `str_env()`, so a
value that YAML mangles becomes a crashloop or a silent misconfiguration rather
than a Helm error. These cases are handled in the templates rather than by
quoting defaults:

- **Large numbers.** Helm parses unquoted YAML numbers in a values file as
  float64, and Go renders anything at or above 1e6 in scientific notation, so
  `contextMaxTokens: 1000000` used to reach the container as `"1e+06"` and
  `int_env()` rejected it at import. (`--set` was never affected: it yields
  int64.) Every environment value now renders through the `seizu.envValue`
  helper, which formats integral numbers as integers and fractions at fixed
  precision, so any magnitude is safe unquoted.
- **`OFF` is a YAML boolean.** `seizu.neo4j.notificationsMinSeverity: OFF` parses
  as `false` under YAML 1.1. The template maps the boolean back to the literal,
  so `OFF`, `"OFF"` and `off` all reach Seizu as `OFF`.
- **Blank values.** `kmsRegion:` with nothing after it is null. The ConfigMap
  leaves that setting out, so Seizu's own default applies.
- **Digits that are not a number.** YAML reads an unquoted `012345670123` as
  octal and rounds a very long number, and what was typed cannot be recovered.
  **Quote every credential and account ID**, and use `--set-string` on the
  command line. The render fails for any credential that is not text, for
  `seizu.sandbox.bedrock.s3.bucketOwner` unless it has 12 digits, and for a
  number too large to hold exactly. Credentials in a Secret you manage
  (`secrets.existingSecret`) never pass through YAML values.

**When adding a setting to `templates/configmap.yaml`, render it with
`{{ include "seizu.envValue" .Values.… }}` rather than `| quote`.** `join` and
`toJson` already produce strings and stay as they are.

Values that are strings to Seizu stay quoted in `values.yaml`
(`seizu.remediation.ghVersion`, `seizu.sandbox.agent.credentialProxyMaxBudget`),
and a secret whose value begins with a YAML indicator character (`*`, `&`, `!`,
`%`, `@`, `` ` ``) must be quoted like any other YAML scalar.

## Upgrading to Seizu 7.0.0

Seizu 7.0.0 removes skillsets: [Agent Plugins](https://github.com/mappedsky/seizu/blob/v7.0.0/docs/root/install/agent-plugins.md) hold every skill. **Read Seizu's [upgrade guide](https://github.com/mappedsky/seizu/blob/v7.0.0/docs/root/install/upgrading.md#700) before you upgrade.** Some checks, such as finding skillset edits that never reached a plugin, are easier while the old release still runs. Seizu applies one data-only PostgreSQL migration (`0023`) at startup.

The chart can now deploy the Trivy worker, for [container image scans](#container-image-scans), with `trivyWorker.enabled`. It is off by default. **Don't add it with `--reuse-values`,** which leaves out the new defaults: use `--reset-then-reuse-values`.

No value is removed. Check these in your values file:

- **`seizu.mcp.enabledBuiltins`:** if it lists `skillsets`, replace it with `plugins`. The old name is ignored, so the tools would be missing. The `plugins` group can also install and delete whole packages, so review who holds `plugins:write` and `plugins:delete` first. An empty list needs no change.
- **`seizu.workflows.queryMaxRows` and `seizu.temporal.workflowMaxResultRows`:** a workflow run that drops rows over its limits now ends as completed with errors. Raise these if your queries return more rows, and see [Rows over the limits](https://github.com/mappedsky/seizu/blob/v7.0.0/docs/root/install/workflows.md#rows-over-the-limits).
- **`cartographyWorker.image.tag`:** the default is still `0.146.0.1`. If you come from Seizu 6.0.0, see [the 6.1.0 notes](#upgrading-to-seizu-610).

If you already run a Trivy worker, upgrade it to `0.77.0.2` for multi-platform images, or replace it with this chart's. An older worker keeps working as before. If graph sync's Image scans dataset is enabled, more is copied after the upgrade [without asking again](https://github.com/mappedsky/seizu/blob/v7.0.0/docs/root/install/upgrading.md#what-graph-sync-copies-after-this-upgrade).

If your release predates Agent Plugins, upgrade to 6.1.0 (chart `0.10.0`) and start it once first. That release turns skillsets into plugins, and 7.0.0 does not.

## Upgrading to Seizu 6.1.0

Read Seizu's [upgrade guide](https://github.com/mappedsky/seizu/blob/master/docs/root/install/upgrading.md#610). At startup, the Temporal worker creates the tables of the bundled Trivy plugin in Seizu's database.

- **`cartographyWorker.image.tag`:** remove it if it is `0.146.0`, or set it to `0.146.0.1`, the new default. The older worker refuses syncs from Seizu 6.1.0. If you deploy the worker separately, upgrade it before Seizu: `0.146.0.1` also accepts syncs from 6.0.0. `helm upgrade --reuse-values` keeps the old tag, so set it there too.
- **Pods restart when their settings change.** The web and Temporal worker pods now roll when an upgrade changes the chart's ConfigMap. Before, they kept the old settings until something else restarted them.
- **Graph sync with its own Neo4j user, or `seizu.graphSync.manageSchema: false`:** before you enable the new Image scans dataset, add its [grants](https://github.com/mappedsky/seizu/blob/master/docs/root/install/graph-sync.md#a-dedicated-user-for-graph-sync-recommended-on-enterprise) and run the schema command again.

| New value | For |
|---|---|
| `seizu.trivy.*` | [Container image scans](#container-image-scans) |
| `cartographyWorker.config.CARTOGRAPHY_TRIVY_SOURCE` | Reading Trivy reports from S3 |
| `cartographyWorker.config.CARTOGRAPHY_AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE` | EKS Pod Identity credentials for the cartography worker |

## Upgrading to Seizu 6.0.0

This chart goes from Seizu 5.5.0 to 6.0.0, so read Seizu's [upgrade guide](https://github.com/mappedsky/seizu/blob/v6.0.0/docs/root/install/upgrading.md) for 5.6.0, 5.7.0 and 6.0.0. Seizu applies eight additive PostgreSQL migrations (`0015` to `0022`) at startup.

### What to change in your values file

- **`cartographyWorker.image`:** remove `repository`, or set it to `ghcr.io/mappedsky/seizu-cartography-worker`. The old `seizu-cartography` image is no longer published and does not work correctly with Seizu 6. Also remove a `tag` that names a Seizu version. The tag is now a cartography version (default `0.146.0`) and no longer follows the chart's app version.
- **`cartographyWorker.command`:** remove it if it names `cartography_sync.worker`.
- **Cartography service addresses:** if a workflow sets a module's address, such as a self-hosted GitLab's URL, set it in `cartographyWorker.config` instead (`gitlab_url` becomes `CARTOGRAPHY_GITLAB_URL`). Then remove that module's run from the workflow and add it again without the address.
- **CVE remediation on E2B cloud:** build the agent template and set `seizu.sandbox.agent.e2bTemplate`. Runs are refused without it. The credential proxy needs its own template too.
- **Unquoted credentials:** put quotes around any credential that is all digits, or that YAML reads as something other than text. The render now fails for one, naming the value, in `secrets.data`, `secrets.extraData` and `cartographyWorker.secrets.data`.
- **`command` or `args`:** if yours names a gunicorn worker class, change `uvicorn.workers.UvicornWorker` to `uvicorn_worker.UvicornWorker`.

| Removed | Replacement |
|---|---|
| `seizu.sandbox.agent.template` | `seizu.sandbox.agent.e2bTemplate`. An empty value no longer picks an official template. |
| `seizu.sandbox.agent.credentialProxyTemplate` | `seizu.sandbox.agent.credentialProxyE2bTemplate` |
| `seizu.sandbox.agent.credentialProxyRequirementsFile` | None. The proxy's requirements are built into its template. |

If you set `SANDBOX_AGENT_TEMPLATE`, `SANDBOX_AGENT_CREDENTIAL_PROXY_TEMPLATE` or `SANDBOX_AGENT_CREDENTIAL_PROXY_REQUIREMENTS_FILE` through `extraEnv`, remove them: remediation runs are refused while any is set.

### What behaves differently

- **CVE data:** findings from different sources now share one `CVE` node, so your own queries that reach a repository from `CVE` need changing. The upgrade guide shows how.
- **CVE remediation follows up its pull requests.** With `secrets.data.remediationGithubToken` set, Seizu fixes CI, rebases, resolves conflicts, and closes pull requests it no longer needs. Set `seizu.remediation.reconcileIntervalSeconds: 0` to turn this off.
- **`graph__query` rejects large cartesian products.** Set `seizu.mcp.graphQuery.cartesianProducts` to `allow` to keep running them.
- **The query console can write queries from a question** where chat is enabled. Each question is a model call. Set `seizu.queryGeneration.enabled: false` to turn it off.
- **Every HTTP request is now logged** as a JSON record on stdout, so check your log volume.

### New values

| Value | For |
|---|---|
| `seizu.encryption.*` | AWS KMS in place of the local encryption keys |
| `secrets.data.delegatedTokenEncryptionKeys`, `seizu.mcp.external.oauthRedirectUri`, `seizu.mcp.external.caFile` | External MCP servers that each user connects to (`auth_mode: user_oauth`) |
| `seizu.neo4j.engine` | ArcadeDB in place of Neo4j |
| `seizu.graphSync.*`, `temporalWorker.secrets.*` | Copying Seizu's own metadata into the graph |
| `seizu.sandbox.provider`, `seizu.sandbox.bedrock.*`, `seizu.sandbox.agent.bedrock.*` | Sandboxes on Amazon Bedrock AgentCore |
| `seizu.search.*`, `seizu.neo4j.livenessCheckTimeout` | Search and connection limits |
| `temporalWorker.serviceAccountName`, `cartographyWorker.serviceAccountName` | Separate cloud permissions for each pod |

All pods share the chart's service account unless you set the last two. If you attach KMS or Bedrock permissions to it, give the cartography worker its own, so that pod does not receive them.

## Upgrading to Seizu 5.x

Read Seizu's own [upgrade guide](https://github.com/mappedsky/seizu/blob/main/docs/root/install/upgrading.md) before deploying; the storage cutover in 5.0.0 is not reversible. Chart-specific changes:

### Chart default changes

- **`seizu.auth.developmentOnlyRequireAuth` now defaults to `true`.** Earlier chart versions shipped `false`, serving every request unauthenticated as `testuser`. Deployments that relied on that default must now either configure authentication (above) or set it back to `false` explicitly. This is a chart change, not a Seizu one — Seizu has always defaulted to requiring auth.

### Removed values

| Removed | Replacement |
|---|---|
| `seizu.reportStore.backend`, `seizu.reportStore.dynamodb.*` | PostgreSQL only. Use `seizu.reportStore.sqlDatabaseUrl`. |
| `seizu.chat.checkpoint.backend`, `.tableName`, `.ttlSeconds`, `.enableCompression`, `.s3Bucket`, `.s3EndpointUrl`, `.s3KeyPrefix` | PostgreSQL only. Use `seizu.chat.checkpoint.databaseUrl`. |
| `seizu.chat.llm.contextMaxChars` | `seizu.chat.llm.contextMaxTokens` (default 40,000). Context is budgeted in tokens against the model's own window. |
| `scheduledChats.*` (worker Deployment) | `seizu.chat.schedules.*`. Scheduled chats are reconciled into Temporal Schedules by `temporalWorker`; `python -m reporting.scheduled_chats` no longer exists. |
| `scheduledQueries.*` (worker Deployment) | `seizu.workflows.*`. Scheduled queries are projected into workflows and executed by `temporalWorker`. Running the old poll loop alongside it would dispatch every action twice. |
| `seizu.reportStore.snowflakeMachineId` | None. Seizu 5.2.0 generates record ids as UUIDv7, which needs no per-replica coordination. |

Seizu's startup **refuses** `REPORT_STORE_BACKEND`, `CHAT_CHECKPOINT_BACKEND` and the removed DynamoDB/S3 settings, even holding their old SQL-selecting values, so leaving them in a values file fails the pod rather than being ignored.

### Defaults that changed meaning

A value carried over from a 4.x values file still pins the old intent:

- `seizu.chat.llm.maxTokens` and `seizu.chat.orchestrator.plannerMaxTokens` now default to `0`, meaning "derive from the model". The old `4096` starves the planner on a reasoning model and collapses every plan to a single step.
- `seizu.chat.run.tokenBudget` and `seizu.chat.run.maxLlmCalls` now default to `0` (derive from the model and the plan).
- `seizu.chat.run.costBudgetUsd` now defaults to `2.0` where it was unlimited. This is the runaway guard; raise it deliberately.
- `seizu.chat.orchestrator.maxParallel` is `8`, matched to `maxExpansion`.

### New in 5.1.0

- `seizu.mcp.graphQuery.rejectUnindexed` (default `true`) makes `graph__query` refuse a plan Neo4j reports a performance notification for, or whose largest cardinality estimate exceeds `seizu.mcp.graphQuery.unindexedMaxEstimatedRows` (100,000). **A query that used to run may now be rejected with `query_plan_rejected`.** Both settings must match on the web service and the Temporal worker; the shared ConfigMap does that automatically.
- `seizu.chat.llm.routerModel` and `seizu.chat.llm.workerSummaryModel` give those two stages their own deployment models.
- `seizu.chat.llm.model` is no longer required when an enabled default model profile supplies a complete model snapshot. Startup now validates every enabled profile's model ids, on the Temporal worker too — a worker configured with a model LiteLLM cannot resolve refuses to start.
- Model profiles seed and export as ordinary configuration (`model_profiles:` in a seed file, applied with `seizu seed`). The chart does not seed configuration; run the CLI against the deployed API.

### New in 5.2.0

- `seizu.reportStore.snowflakeMachineId` is removed. Seizu now generates record ids as UUIDv7 rather than Snowflake ids, so nothing has to be unique per replica any more and `SNOWFLAKE_MACHINE_ID` is no longer read. Unlike the 5.0.0 storage settings, an unknown environment variable is ignored rather than refused, so a values file still carrying the key deploys — it just does nothing. Ids generated before the upgrade are untouched.

### New in 5.3.0

- No configuration changes: 5.3.0 adds, removes and renames nothing the chart renders.
- **Upgrade from 5.2.0 if chat is enabled.** 5.2.0's UUIDv7 ids were rejected by the chat routes' own validation, which still required the digits-only Snowflake shape. Every session created on 5.2.0 answered `422` to its own rename and to turn admission, so chat was unusable; sessions created before the 5.2.0 upgrade kept working. Nothing needs to be rewritten — both id shapes are accepted.

### New in 5.4.0

- Seizu applies two additive PostgreSQL migrations (`0012`, `0013`) at startup; no settings were removed.
- `seizu.mcp.confirmationElicitationMode` defaults to `url`. An elicitation-capable MCP client calling a confirmation-gated tool is sent to Seizu's signed-in confirmation page. Set it to `form` to trust a client-side dialog, `permission` to use that dialog only for callers with `chat:bypass_permissions`, or `off` to return confirmation content as in earlier releases. Set the same value for the web service and Temporal worker; this chart does so through their shared ConfigMap.
- `seizu.telemetry.recordPrompts` and `seizu.telemetry.contentMaxChars` control the new, separate prompt-tracing opt-in and the per-attribute content cap. `recordContent` now covers model results plus tool input/output only. A deployment that used `recordContent: true` to export prompts must also set `recordPrompts: true`.
- External MCP proxy entries now accept `protocol_mode`, `client_credentials`, `user_authorization`, and `read_timeout_seconds`. Per-user gateway access through `user_authorization` is experimental; its client secret is named by `client_credentials.client_secret_env` and belongs in `secrets.extraData` or `extraEnvFrom` for both web and Temporal worker pods.

### New in 5.5.0

- Seizu applies one additive PostgreSQL migration (`0014`, the `chat_elicitations` table) at startup; no settings were removed.
- **Denied action confirmations are budgeted rather than sticky, and this applies on upgrade.** An identical denied action gets one extra prompt (`seizu.actionConfirmationDenialRetries`, default `1`; `0` restores one prompt per action). Five unexpired denials per user, source and session refuse further prompts, including calls with changed arguments (`seizu.actionConfirmationSessionDenialLimit`, default `5`, minimum `1`). The window is still `seizu.actionConfirmationTtlSeconds`.
- External MCP servers can ask for input during a chat tool call. It is off until enabled twice: set `seizu.mcp.external.elicitationEnabled: true` (the shared ConfigMap delivers it to both the web service and Temporal worker) and add `elicitation: {form: true, url: true}` to each opted-in proxy. URL requests also require `user_authorization.reauthorize_url` on the same origin as the requested URL. Submitted form values are not redacted from tool results, so they can enter chat history and model context; credentials belong in URL elicitation. `seizu.chat.elicitation.ttlSeconds` (default `3600`, clamped 1–86400) and `seizu.chat.elicitation.maxFields` (default and ceiling `32`) bound the requests.

## Chat assistant

The chat assistant is disabled by default. Every turn runs as a Temporal workflow and is streamed from an append-only event log, so enabling it requires an LLM provider, a PostgreSQL checkpoint database, and a reachable Temporal server with a worker:

```sh
helm upgrade --install seizu ./charts/seizu \
  --set seizu.chat.enabled=true \
  --set seizu.chat.llm.provider=litellm \
  --set seizu.chat.llm.model=anthropic/claude-sonnet-4-5 \
  --set seizu.chat.checkpoint.databaseUrl=postgresql://postgres:5432/seizu-chat-checkpoints \
  --set seizu.temporal.address=temporal.default.svc.cluster.local:7233 \
  --set temporalWorker.enabled=true \
  --set secrets.data.anthropicApiKey=<key>
```

- `seizu.chat.llm` configures the model, generation limits, context budgeting against the model's window, prompt caching, history compaction, and per-stage model and reasoning-effort overrides (router/planner/worker/workerSummary/verifier/sandbox/synthesizer/economy).
- `seizu.chat.orchestrator` controls plan/dispatch/verify orchestration, including `distributed.*` — running each independent plan step as its own Temporal activity, placed across the worker fleet.
- `seizu.chat.run` holds the per-run budget. A run is budgeted in **dollars** (`costBudgetUsd`); the token and call ceilings are backstops for a model LiteLLM cannot price.
- `seizu.chat.memory` bounds what earlier sub-agents and earlier turns carry forward.
- `seizu.chat.turn` bounds one interactive turn and how long its event log stays replayable.
- `seizu.chat.schedules` gates scheduled chats (recurring headless runs). There is no separate worker: `temporalWorker` reconciles them into Temporal Schedules.
- `seizu.chat.sessionReap` retires sessions nobody has come back to. **It deletes chat history**, transcript included, and the first sweep after enabling it collects everything already past `idleSeconds`. Off by default.
- `seizu.temporal.maxConcurrentActivities` is the cluster-wide bound on distributed plan steps; `seizu.chat.orchestrator.maxParallel` bounds one turn. Size the former for the fleet before enabling distributed steps at scale.
- Provider API keys go in `secrets.data` (`chatLlmApiKey`, or the per-provider `openaiApiKey`, `anthropicApiKey`, `geminiApiKey`, `googleApiKey`, `deepseekApiKey`).

## Temporal worker

`temporalWorker` runs `python -m reporting.temporal_worker` and owns interactive chat turns, distributed plan steps, scheduled chats, configurable workflows, code-defined activities (`cve_repo_report`, `cve_dependency_remediation`, `cartography_sync`, `trivy_image_scan`) and the chat session reaper. Configure the connection through `seizu.temporal.*` and allowlist code-defined activity types with `seizu.temporal.enabledWorkflows`.

The CVE dependency remediation workflow additionally needs `secrets.data.remediationGithubToken`, a sandbox provider (`secrets.data.sandboxApiKey` and `seizu.sandbox.agent.e2bTemplate` for E2B cloud, `seizu.sandbox.domain` for self-hosted, or `seizu.sandbox.agent.bedrock.*` for Amazon Bedrock), and a coding-agent credential (`seizu.sandbox.agent.apiKeyCommand` recommended, or `secrets.data.sandboxAgentApiKey`); tune it via `seizu.remediation.*`.

## Configurable workflows

Workflows are the scheduling and automation interface. Configure activity modules and execution limits through `seizu.workflows.*`. Use `extraEnv`, `extraEnvFrom`, and `secrets.extraData` to provide cloud credentials, Slack tokens, or other action-module secrets.

## External MCP proxies

`seizu.mcp.external.proxies` is serialized verbatim into `MCP_EXTERNAL_PROXIES`, so its entries use the upstream snake_case field names and unknown keys are rejected at startup. A proxy credential is named by `token_env` or `client_credentials.client_secret_env` rather than embedded in the JSON — supply that variable through `secrets.extraData` or `extraEnvFrom`:

```yaml
seizu:
  mcp:
    external:
      enabled: true
      proxies:
        - name: github
          url: http://mcp-proxy.default.svc.cluster.local:8080/mcp/github
          transport: streamable_http
          auth_mode: bearer
          token_env: MCP_EXTERNAL_PROXY_TOKEN
secrets:
  extraData:
    MCP_EXTERNAL_PROXY_TOKEN: <token>
```

Proxies with `auth_mode: user_oauth` let each user connect their own account. They need `seizu.mcp.external.oauthRedirectUri`, and an encryption key for the stored grants: `secrets.data.delegatedTokenEncryptionKeys`, or `seizu.encryption.delegatedTokenKmsKeyId` for AWS KMS.

## Graph sync

`seizu.graphSync.enabled=true` lets admins copy metadata of Seizu's own records into the graph; each dataset stays off until an admin enables it. Graph sync needs `temporalWorker` and write access to Neo4j. Give it its own Neo4j user in `temporalWorker.secrets.data.graphSyncNeo4jUser` and `graphSyncNeo4jPassword`, which only the Temporal worker receives, so `secrets.data.neo4jUser`, which runs users' queries, can stay read-only.

## Tracing

`seizu.telemetry.otlpEndpoint` turns on OTLP spans covering the turn, its dispatch batches, each plan step and every model call — the one view spanning the web service, the turn activity and the step activities it fans out to. Collector credentials go in `secrets.data.telemetryOtlpHeaders`. `seizu.telemetry.recordContent` is off by default and records model results plus tool input/output when enabled. Prompts and rendered skill bodies need the separate `seizu.telemetry.recordPrompts` opt-in; `contentMaxChars` caps every content-bearing span attribute.

## Cartography sync worker

Scheduled Cartography syncs require both the Seizu Temporal orchestration worker and the dedicated credential-bearing activity worker:

```sh
helm upgrade --install seizu ./charts/seizu \
  --set temporalWorker.enabled=true \
  --set cartographyWorker.enabled=true \
  --set-string cartographyWorker.secrets.data.CARTOGRAPHY_NIST_NVD_TOKEN=<key>
```

The dedicated worker defaults to `ghcr.io/mappedsky/seizu-cartography-worker:0.146.0.1`. It is versioned by cartography release rather than with Seizu, contains cartography and a thin Temporal activity worker, and does not receive the main Seizu Secret. It refuses runs from a Seizu whose cartography plugin it does not list as compatible, so upgrade the worker before or with Seizu.

- `seizu.cartography.*` configures the task queue, module allowlist, module timeout/wait, and retry count used by the web and Temporal workers.
- `cartographyWorker.neo4jUri` defaults to `seizu.neo4j.uri`. Neo4j credentials belong in `cartographyWorker.secrets.data.CARTOGRAPHY_NEO4J_USER` and `CARTOGRAPHY_NEO4J_PASSWORD`.
- `cartographyWorker.config` lists supported non-secret worker variables using their exact environment names, including service addresses, SDK profiles/paths, StatsD, `LOG_LEVEL`, and `CARTOGRAPHY_BIN`. Operators configure service addresses because Cartography sends the module's credentials there. File-valued options can be mounted at the fixed image paths with `cartographyWorker.extraVolumes` and `extraVolumeMounts`.
- `cartographyWorker.secrets.data` lists every credential variable the cartography 0.146.0.1 worker reads. For an externally managed Secret, set `cartographyWorker.secrets.create=false` and `cartographyWorker.secrets.existingSecret`; its keys must use the listed `CARTOGRAPHY_*` names.
- `cartographyWorker.serviceAccountName` names an existing service account for this pod alone. By default all pods share the chart's, so set it if that one carries cloud permissions meant for Seizu.
- `seizu.cartography.enabledModules` is empty by default, allowing all registered modules. Set it to a reviewed list to enforce the same allowlist in the UI, dispatcher, and credential-bearing worker.

The registry supports these cartography 0.146.0 modules: `aibom`, `airbyte`, `anthropic`, `aws`, `azure`, `baseten`, `bbot`, `bigfix`, `bitbucket`, `circleci`, `cloudflare`, `crowdstrike`, `cve`, `cve_metadata`, `databricks`, `datadog`, `devin`, `digitalocean`, `docker_scout`, `duo`, `fireworks`, `fivetran`, `gcp`, `github`, `gitlab`, `googleworkspace`, `gsuite`, `hex`, `huntress`, `jamf`, `jira`, `jumpcloud`, `kandji`, `keycloak`, `kubernetes`, `langsmith`, `lastpass`, `microsoft`, `miradore`, `modal`, `neon`, `netlify`, `notion`, `oci`, `oci_registry`, `okta`, `onepassword`, `ontology`, `openai`, `opsgenie`, `orca`, `pagerduty`, `pylon`, `railway`, `salesforce`, `scaleway`, `semgrep`, `sentinelone`, `sentra`, `sentry`, `slack`, `snipeit`, `snowflake`, `socketdev`, `spacelift`, `subimage`, `supabase`, `sweet`, `syft`, `tailscale`, `tenable`, `trivy`, `trufflehog`, `ubuntu`, `vercel`, `wiz`, `workday`, `workos`, `zendesk`, `zitadel`, `zizmor`, and `zoom`, plus `create-indexes` and `analysis`. The [plugin's module list](https://github.com/mappedsky/seizu-cartography-worker-plugin/blob/v0.146.0/docs/modules.md) says which variables each one reads.

### Named OCI registries

Set `cartographyWorker.ociRegistries` to offer registry choices in `oci_registry` runs.
This requires Seizu with Cartography workflow plugin `0.146.0.2` or a compatible release
and a Cartography worker that supports named profiles. The worker receives the profiles
and Seizu receives their IDs.

```yaml
cartographyWorker:
  ociRegistries:
    ghcr:
      url: https://ghcr.io
      repositories_from_query: true
    internal:
      url: https://registry.example.com
      authenticated: true
```

For an authenticated profile, use HTTPS and set the username and password in the worker Secret.
For `internal`, the keys are `CARTOGRAPHY_OCI_REGISTRY_INTERNAL_USERNAME` and
`CARTOGRAPHY_OCI_REGISTRY_INTERNAL_PASSWORD`. Profile IDs are uppercased, with hyphens replaced by underscores.

Give each registry host one profile and one inventory source. Provide its full repository scope
using `repositories`, or set `repositories_from_query: true` and connect a graph query to the
Cartography activity. If neither is configured, Cartography uses the registry's catalog.
Include `oci_registry` in any configured module allowlist.
When enabling profiles, replace existing OCI runs with runs that select a registry. If the profile map
is empty, the worker still supports `cartographyWorker.config.CARTOGRAPHY_OCI_REGISTRY_URL`.

## Container image scans

The `trivy_image_scan` workflow activity scans container images with Trivy. The scans run on a worker of their own, which holds the registry credentials and receives none of Seizu's:

```yaml
temporalWorker:
  enabled: true
trivyWorker:
  enabled: true
  serviceAccount:
    annotations:
      eks.amazonaws.com/role-arn: arn:aws:iam::123456789012:role/seizu-trivy
  config:
    TRIVY_ALLOWED_REGISTRIES: 123456789012.dkr.ecr.us-east-1.amazonaws.com
    TRIVY_RESULTS_LOCATION: s3://acme-security-reports/trivy
  cache:
    persistence:
      enabled: true
cartographyWorker:
  enabled: true
  config:
    CARTOGRAPHY_TRIVY_SOURCE: s3://acme-security-reports/trivy/  # with the trailing slash
```

It defaults to `ghcr.io/mappedsky/seizu-trivy-worker:0.77.0.2`, versioned by Trivy release rather than with Seizu. [Seizu's guide](https://github.com/mappedsky/seizu/blob/v7.0.0/docs/root/install/trivy-image-scan.md) describes the workflow, and [the worker's README](https://github.com/mappedsky/seizu-trivy-worker/blob/v0.77.0.2/README.md) its settings and the permissions it needs.

- **Credentials:** prefer a role for `trivyWorker.serviceAccount`, which is this pod's alone. Otherwise use `trivyWorker.secrets`. For registries that take a username and password, name a `kubernetes.io/dockerconfigjson` Secret in `trivyWorker.dockerConfigSecret`. Give it read access to images only.
- **Reports on a volume** instead of S3: mount one that several pods can use in `trivyWorker.extraVolumes` and `extraVolumeMounts`, and set `TRIVY_RESULTS_LOCATION` to its path. Mount it read-only at `/etc/cartography/reports/trivy` in the cartography worker with `cartographyWorker.extraVolumes` and `extraVolumeMounts`.
- **Cache:** without `trivyWorker.cache.persistence.enabled`, each new pod downloads Trivy's databases again. With it, each replica has its own volume. The volumes stay after you uninstall or scale down.
- **Disk space:** by default a pod can use 12 GiB in `/tmp`, for images up to 10 GB, and 10 GiB of cache. For smaller nodes, lower `config.TRIVY_MAX_IMAGE_SIZE` and `tmpSize` together.
- **More scans at once:** set `trivyWorker.replicaCount` and `seizu.trivy.parallelScans` to the same number.
- **Network policy:** `trivyWorker.networkPolicy`, on by default, allows only DNS, Temporal's port, and port 443 of public addresses. **Add what else you need to `extraEgress`:** a registry on a private address or another port, a VPC endpoint, an egress proxy, or the credential endpoint of EKS Pod Identity or GKE workload identity. Your cluster's network plugin must enforce network policies for it to have an effect. Network policies see the pod's port, so set `networkPolicy.temporal.port` if Temporal's Service maps its port to another.
- `seizu.trivy.*` sets the task queue, time limits, retries and how often images are scanned again, for the web service and the Temporal worker.

If you run the worker outside this chart, leave `trivyWorker.enabled` off, and give it the same Temporal address, namespace and task queue (`seizu.trivy.taskQueue`).

## Sandbox delegation

`seizu.sandbox.enabled=true` enables the `sandbox__delegate` chat tool for isolated code execution. Sandboxes are network-isolated by default (`seizu.sandbox.allowInternet=false`).

`seizu.sandbox.provider` is `e2b` (E2B cloud, or a self-hosted service at `seizu.sandbox.domain`) or `bedrock` (Amazon Bedrock AgentCore Runtime, configured by `seizu.sandbox.bedrock.*`). On Bedrock the pods need AWS credentials; see [the sandbox guide](https://mappedsky.github.io/seizu/install/sandbox.html).

`seizu.sandbox.sessionPersist` (on by default) suspends a thread's sandbox between turns — keeping full VM state, memory included — so a follow-up turn reads files earlier turns wrote. Set `seizu.deploymentId` whenever the sandbox credentials are shared with another Seizu installation: it is the only ownership claim the reaper acts on.
