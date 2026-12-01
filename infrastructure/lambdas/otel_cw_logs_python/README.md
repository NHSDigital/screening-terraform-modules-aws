<!-- vale off -->
<!-- markdownlint-disable -->
# OTel CloudWatch Logs Forwarder Lambda

This Lambda function receives CloudWatch Logs subscription filter events, converts
them into OpenTelemetry log records, and forwards them to an OTLP collector endpoint.

## What it does

The handler in `function.py` is responsible for:

- decoding CloudWatch Logs subscription filter events (base64 + gzip compressed JSON)
- converting each log event into an OTLP `LogRecord` with the raw message as the body
- enriching logs with standard resource attributes:
  - `service.name` — defaults to the CloudWatch log group name
  - `cloud.provider` — `aws`
  - `cloud.region` — from the Lambda's `AWS_REGION` environment variable
  - `cloud.account.id` — from the log event's `owner` field
- adding per-record attributes: `aws.cloudwatch.log_group` and `aws.cloudwatch.log_stream`
- merging additional resource attributes from the `OTEL_RESOURCE_ATTRIBUTES` environment
  variable (comma-separated `key=value` pairs), which can override any default
- optionally applying per-log-group resource attribute overrides from
  `LOG_GROUP_RESOURCE_ATTRIBUTES` (regex selectors, with `/...` normalized to `^/...`)
- optionally extracting resource attributes from the log group name via a
  `LOG_GROUP_REGEX` named-group regex pattern
- optionally extracting per-record log attributes from each log message via:
  - `LOG_LINE_REGEX` — a named-group regex applied to the raw message text
  - `LOG_LINE_JSON_PATHS` — dot-notation paths into JSON-structured log lines
- optionally redacting, hashing or removing sensitive data before export via
  `LOG_REDACTION_CONFIG` (regexes over the raw text, JSONPaths into JSON lines)
- selecting per-log-group auth tokens via named token maps and selectors
- selecting auth tokens from final resource attributes via
  `OTEL_ATTRIBUTE_AUTH_TOKEN_MAP`
- exporting the OTLP log records to an endpoint over gRPC or HTTP/protobuf
- batching Firehose records by auth token, subject to an uncompressed request-size limit
- optionally pacing OTLP pushes with a `RATE_LIMIT` (pushes per second) rate limiter
- emitting best-effort forwarder instrumentation metrics
  (`forwarder.records.processed`, `forwarder.records.failed`,
  `forwarder.export.duration`)
- record-count metrics carry `type=cwlogs` (duration has no `type` label)
- skipping CloudWatch control messages gracefully

## Environment variables

| Variable | Required | Default | Description                                                                                                  |
|---|---|---|--------------------------------------------------------------------------------------------------------------|
| `OTLP_ENDPOINT` | **yes** | — | Collector endpoint (e.g. `https://collector:4317`)                                                           |
| `OTLP_PROTOCOL` | no | `grpc` | `grpc` or `http/protobuf`                                                                                    |
| `OTLP_MAX_BATCH_BYTES` | no | `4194304` | Maximum uncompressed OTLP logs request size in bytes for Firehose exports; must be a positive integer |
| `OTLP_LOG_BATCH_DETAILS` | no | `false` | Log batch log groups in each OTLP logs request receiving a response; `true` or `false` |
| `LOG_GROUP_AUTH_TOKEN_MAP` | no | — | JSON object mapping regex log-group selectors to named tokens from `OTLP_AUTH_TOKEN_SECRET_ID_MAP` |
| `LOG_GROUP_REGEX` | no | — | Regex with named groups to extract resource attributes from the log group name (see below)                   |
| `OTLP_AUTH_TOKEN_SECRET_ID_MAP` | **yes** | — | JSON object of named Secrets Manager secret IDs/ARNs (e.g. `{"default":"my-secret"}`); token values are fetched at cold start |
| `LOG_LINE_REGEX` | no | — | Regex with named groups to extract log record attributes from each log message (see below)                   |
| `LOG_LINE_JSON_PATHS` | no | — | JSON path extraction mappings for structured log lines (see below)                                           |
| `LOG_REDACTION_CONFIG` | no | — | JSON array of redaction rules applied to each message before export (see below) |
| `LOG_REDACTION_CONFIG_FILE` | no | — | Path of a JSON file holding the redaction rules (e.g. `/opt/redaction.json` from a layer); mutually exclusive with `LOG_REDACTION_CONFIG` |
| `HASH_SALT` | no | — | Default salt for `hash` redaction rules that don't set `salt` |
| `OTEL_RESOURCE_ATTRIBUTES` | no | — | Extra resource attributes (`key=value,key=value`); highest precedence                                        |
| `LOG_GROUP_RESOURCE_ATTRIBUTES` | no | — | JSON object mapping regex log-group selectors to `key=value,...` resource attributes |
| `OTEL_ATTRIBUTE_AUTH_TOKEN_MAP` | no | — | JSON object mapping `resource.attr=regex` selectors to named tokens from `OTLP_AUTH_TOKEN_SECRET_ID_MAP` |
| `RATE_LIMIT` | no | unlimited | Maximum OTLP pushes per second; `0`, empty, or invalid means unlimited                                       |
| `AWS_REGION` | auto | `eu-west-2` | Set automatically in the Lambda runtime                                                                      |

Firehose batches retain each payload's resource attributes. A failed export marks
all contributing Firehose records as `ProcessingFailed`. A record split across
multiple batches may have been partly delivered before another batch fails;
reprocessing that record can therefore duplicate logs. A single log record
that cannot fit within the configured limit is not sent and its Firehose record
is marked `ProcessingFailed`. Direct CloudWatch Logs subscription events are not
batched across invocations.

For a temporary batching test, set `OTLP_LOG_BATCH_DETAILS=true` in the Lambda
environment. An `OTLP log batch received a response` entry contains the protocol,
distinct `group_count`, `log_groups`, `log_records`, and `resource_count` for one
OTLP logs request. Multiple groups in the same entry show they were sent together.
Group names are sanitized and truncated to 128 characters; message bodies and
authentication tokens are not logged. Retried requests may produce additional
attempts, and an OTLP partial rejection is reported separately as a warning.
Disable this diagnostic after testing.

### Auth tokens

`OTLP_AUTH_TOKEN_SECRET_ID_MAP` is required and is the only way to supply
tokens, which keeps token values out of the Lambda environment. It is a JSON
object of `{token_name: secret_id_or_arn}`; each secret's `SecretString` is the
plain token. The values are fetched with `secretsmanager:GetSecretValue` once
per cold start (and `kms:Decrypt` if the secret uses a customer-managed key). A
`default` token is required; the selector mappings below pick other named
tokens:

```
OTLP_AUTH_TOKEN_SECRET_ID_MAP={"default":"otel-collector-token","pid":"otel-collector-token-pid"}
```

`LOG_GROUP_AUTH_TOKEN_MAP` selects auth tokens by log group. It is a JSON
object where keys are selectors and values are **token names** from
`OTLP_AUTH_TOKEN_SECRET_ID_MAP`:

- keys are regex patterns
- if a key starts with `/`, the lambda prepends `^` so it matches from the
  start of the log group name

If no selector matches, `default` is used.

At startup, the lambda validates that every `LOG_GROUP_AUTH_TOKEN_MAP` value
exists as a key in `OTLP_AUTH_TOKEN_SECRET_ID_MAP`.

`OTEL_ATTRIBUTE_AUTH_TOKEN_MAP` allows auth token selection from final
resource attributes. Keys are `resource.attribute.key=regex` selectors, values
are token names from `OTLP_AUTH_TOKEN_SECRET_ID_MAP`.

This mapping is applied **after** log-group token selection and after resource
attribute enrichment (defaults, `LOG_GROUP_REGEX`, `OTEL_RESOURCE_ATTRIBUTES`,
and `LOG_GROUP_RESOURCE_ATTRIBUTES`), so it can override the token chosen by
`LOG_GROUP_AUTH_TOKEN_MAP`.

Example `LOG_GROUP_AUTH_TOKEN_MAP` JSON:

```json
{
  "^/aws/lambda/pid-": "pid",
  "/aws/lambda/platform-api": "default"
}
```

Example `OTEL_ATTRIBUTE_AUTH_TOKEN_MAP` JSON:

```json
{
  "deployment.environment.name=.*-prod": "pid"
}
```

### `LOG_GROUP_REGEX`

A Python regex applied to the CloudWatch log group name.  Named capture groups
are converted to OTel resource attribute keys — because regex group names cannot
contain dots, use **double underscores** (`__`) as the dot separator:

| Regex group name | OTel attribute key |
|---|---|
| `service__name` | `service.name` |
| `deployment__environment__name` | `deployment.environment.name` |

Groups that don't participate in the match or capture an empty string are
silently skipped.

**Precedence** (last wins): built-in defaults → `LOG_GROUP_REGEX` → `OTEL_RESOURCE_ATTRIBUTES` → `LOG_GROUP_RESOURCE_ATTRIBUTES`.

### `LOG_GROUP_RESOURCE_ATTRIBUTES`

Optional JSON object where each key is either:

- a regex pattern
- if a key starts with `/`, the lambda prepends `^` so it matches from the
  start of the log group name

Each value is a resource attribute string in the same format as
`OTEL_RESOURCE_ATTRIBUTES` (`key=value,key=value`).

When multiple entries match the same log group, later entries overwrite earlier
ones for duplicate keys.

Example:

```json
{
  "/aws/lambda/payment-api": "service.name=payment-api,deployment.environment=prod",
  "^/aws/lambda/": "cloud.platform=aws_lambda"
}
```

**Example** — extract `service.name` and `deployment.environment.name` from log
groups like `/prod/payment-api`:

```
LOG_GROUP_REGEX=^/(?P<deployment__environment__name>[^/]+)/(?P<service__name>.+)$
```

### `LOG_LINE_REGEX`

A Python regex applied to each log message.  Named capture groups become log
record attributes, using the same `__` → `.` convention as `LOG_GROUP_REGEX`.

Two formats are supported:

**Simple format** — a single regex string applied to all log groups:

```
LOG_LINE_REGEX=\[(?P<severity__text>[A-Z]+)\] (?P<trace__id>[a-f0-9]+)
```

**JSON array format** — each entry has a `regex` and an optional `log_group`
regex that restricts extraction to matching log groups:

```json
[
  {"regex": "\\[(?P<severity__text>[A-Z]+)\\]"},
  {"regex": "requestId=(?P<request__id>\\S+)",
   "log_group": "^/aws/lambda/"}
]
```

Entries without a `log_group` field apply to all log groups.  The format is
auto-detected: if the value starts with `[` it is parsed as JSON, otherwise the
simple format is used.  When multiple entries match the same log line, later
entries overwrite earlier ones for the same attribute key.

### `LOG_LINE_JSON_PATHS`

Extracts attributes from JSON-structured log lines.  Two formats are supported:

**Simple format** — comma-separated `attr=json.path` pairs (applies to all log
groups):

```
LOG_LINE_JSON_PATHS=severity.text=level,request.id=requestContext.requestId
```

**JSON array format** — each entry can include an optional `log_group` regex so
that extraction only applies to matching log groups:

```json
[
  {"attr": "severity.text", "path": "level"},
  {"attr": "request.id", "path": "requestContext.requestId",
   "log_group": "^/aws/lambda/"}
]
```

Entries without a `log_group` field apply to all log groups.  The format is
auto-detected: if the value starts with `[` it is parsed as JSON, otherwise the
simple format is used.

Paths are dot-separated object keys (`response.statusCode` resolves
`{"response": {"statusCode": 200}}`).  Non-string values are converted with
`str()`.  Lines that are not valid JSON, or paths that don't exist, are silently
skipped.

### `LOG_REDACTION_CONFIG`

Redacts sensitive data from every log message before it is exported. Redaction
runs before `LOG_LINE_REGEX` / `LOG_LINE_JSON_PATHS`, so extracted attributes
only ever see the redacted text. The value is a JSON array of rules; each rule
has exactly one selector. Lambda limits the whole environment to 4 KB, so for
larger configs put the same JSON array in a file (in the package or a Lambda
layer) and set `LOG_REDACTION_CONFIG_FILE` to its path instead; setting both is
an error, as is a file that cannot be read.

| Selector | Applies to | Actions |
|---|---|---|
| `regex` | the raw message text, JSON or not | `redact` (default), `hash` |
| `path` | a JSONPath into a JSON log line (parsed from the first `{`) | `redact` (default), `hash`, `remove` |

| Action | Options | Effect |
|---|---|---|
| `redact` | `replacement` (default `[REDACTED]`) | Replace the match / value |
| `hash` | `salt` (default `HASH_SALT`, else empty) | Replace with the SHA-256 hex digest of `salt + text`; non-string JSON values are hashed as compact sorted-key JSON (as in the eventbridge forwarders) |
| `remove` | — | Delete the key / array item (`path` rules only) |

Every rule also accepts an optional `log_group` regex that restricts it to
matching log groups.

```json
[
  {"regex": "\\b[0-9]{3} ?[0-9]{3} ?[0-9]{4}\\b", "replacement": "[NHS_NUMBER]"},
  {"regex": "secret=([^&\\s]+)"},
  {"path": "$.user.email", "action": "hash"},
  {"path": "$.headers.authorization", "action": "remove", "log_group": "^/aws/lambda/api"}
]
```

- **Regex capture groups** — when a `regex` has capture groups, only the text
  captured by the groups is replaced (`secret=([^&\s]+)` keeps `secret=`);
  without groups the whole match is replaced. Empty matches are ignored.
- **JSONPath** — the same portable subset as the eventbridge forwarders: `$`,
  `.key`, `['key']`, `[0]`, `[-1]`, `.*` / `[*]` (no recursive descent,
  filters or slices). Lines without a parseable JSON object are left for the
  `regex` rules.
- **Order** — `path` rules run first, then `regex` rules in order on the
  resulting text.
- **Formatting** — when a `path` rule matches, the JSON object is re-serialized
  as compact JSON (key order kept); any text prefix and trailing whitespace are
  preserved. Lines no `path` rule matches are forwarded byte-for-byte.
- **Fail closed** — invalid config (bad JSON, unknown keys or actions, invalid
  regex or JSONPath) fails the Lambda at cold start rather than forwarding
  unredacted logs.
- **Regex dialects** — the Python, Go (RE2) and Rust ports use their native
  regex engines; prefer `[0-9]` over `\d` and avoid lookarounds/backreferences
  so a config behaves the same in every port.

> Hashing low-entropy identifiers (e.g. NHS numbers) without a secret salt can
> be reversed by brute force. Set `HASH_SALT` (or a per-rule `salt`) and treat
> it as a secret; a rule's own `salt` (even `""`) takes precedence.

## How to use

Attach this Lambda as the destination for a CloudWatch Logs subscription filter
or as a Kinesis Firehose transformation Lambda. The handler supports both
invocation patterns:

- **Firehose transform**: event contains `records` — each record holds a
  base64-encoded CloudWatch Logs payload (gzipped or raw JSON).
- **Direct CW Logs subscription**: event contains `awslogs.data` — a single
  base64+gzipped payload.

In either case the forwarder transforms the log events and forwards them to the
configured OTLP endpoint.

## Local development

The Lambda source lives alongside its tests in this directory:

- `function.py`
- `function_tests.py`
- `requirements.txt`

Run the tests from the repository root with:

```bash
poetry run pytest lambdas/otel_cw_logs_python/function_tests.py
```

## Building the deployment zip

The `package.sh` script builds a Lambda-ready zip with compiled dependencies
(`grpcio`) targeting the correct Python version **and** CPU architecture.  This
is critical because `grpcio` ships platform-specific C extensions — a wheel
built for the wrong runtime or architecture will fail at import time with a
`cygrpc` error.

```bash
# Default: Python 3.12, arm64 (matches the Terraform lambda_architecture default)
./package.sh

# Explicit version and architecture
./package.sh 3.12 arm64
./package.sh 3.13 x86_64
```

Or build all Python lambda packages at once from the repo root:

```bash
make lambda-package                                 # 3.12 / arm64
make lambda-package PYTHON_VERSION=3.13 ARCHITECTURE=x86_64
```

The output zip lands in `build/` at the repository root (e.g.
`build/otel-cw-logs-python-py3.12-arm64.zip`) and can be passed directly to the
Terraform module's `lambda_package` variable.

> **Important:** the `PYTHON_VERSION` and `ARCHITECTURE` arguments must match
> the `lambda_runtime` and `lambda_architecture` variables used in your
> Terraform configuration, otherwise the Lambda will fail to start.

<!-- markdownlint-restore -->
<!-- vale on -->
