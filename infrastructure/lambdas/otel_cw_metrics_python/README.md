<!-- vale off -->
<!-- markdownlint-disable -->
# OTel CloudWatch Metrics Transformer Lambda

This Lambda function receives CloudWatch Metric Stream records, transforms them into
OpenTelemetry-friendly metrics, and forwards the result to an OTLP collector endpoint.
It is used as the in-flight transformer in the CloudWatch metrics pipeline for this
repository.

## What it does

The handler in `function.py` is responsible for:

- parsing one or more length-prefixed CloudWatch Metric Stream protobuf messages from a
  Firehose record
- converting metric names to either:
  - `prom` format, for Prometheus-style series names, or
  - `aws` format, for pass-through CloudWatch OTLP metrics
- expanding CloudWatch `Dimensions` into top-level metric attributes
- applying optional keep/exclude filters to the final metric names
- selecting per-request auth tokens from resource attributes via named token
  maps and `OTEL_ATTRIBUTE_AUTH_TOKEN_MAP` selectors
- exporting the transformed metrics to an OTLP endpoint over gRPC or HTTP/protobuf
- batching resources from all Firehose records by auth token, subject to an
  uncompressed request-size limit
- emitting best-effort forwarder instrumentation metrics
  (`forwarder.records.processed`, `forwarder.records.failed`,
  `forwarder.export.duration`)

## Environment variables

| Variable | Required | Default | Description                                                                                    |
|---|---|---|------------------------------------------------------------------------------------------------|
| `OTLP_ENDPOINT` | **yes** | — | Collector endpoint (e.g. `https://collector:4317`)                                             |
| `OTLP_PROTOCOL` | no | `grpc` | `grpc` or `http/protobuf`                                                                      |
| `OTLP_MAX_BATCH_BYTES` | no | `4194304` | Maximum uncompressed OTLP metrics request size in bytes; must be a positive integer |
| `OTLP_AUTH_TOKEN_SECRET_ID_MAP` | **yes** | — | JSON object of named Secrets Manager secret IDs/ARNs (e.g. `{"default":"my-secret"}`); token values are fetched at cold start |
| `OTEL_ATTRIBUTE_AUTH_TOKEN_MAP` | no | — | JSON object mapping `resource.attr=regex` selectors to named tokens from `OTLP_AUTH_TOKEN_SECRET_ID_MAP` |
| `METRIC_FORMAT` | no | `prom` | `prom` rewrites metrics into Prometheus-style series; `aws` passes them through                |
| `KEEP_METRICS_REGEX` | no | — | When set, only metrics whose final name matches are kept                                       |
| `EXCLUDE_METRICS_REGEX` | no | — | When set, metrics whose final name matches are dropped                                         |
| `OTEL_RESOURCE_ATTRIBUTES` | no | — | Extra resource attributes (`key=value,key=value`)                                              |
| `AWS_REGION` | auto | `eu-west-2` | Set automatically in the Lambda runtime                                                        |

### Batching

ResourceMetrics from every record in a Firehose invocation are combined into one
export per auth token. Each resource keeps its own attributes, and a new export
starts whenever adding a resource would take the request over
`OTLP_MAX_BATCH_BYTES`. If an export fails, every Firehose record that contributed
to it is marked `ProcessingFailed`. A record whose resources were split across
exports may already be partly delivered when another export fails, so
reprocessing it can duplicate metrics. A single resource larger than the limit is
not sent, and its record is marked `ProcessingFailed`.

### Auth tokens

`OTLP_AUTH_TOKEN_SECRET_ID_MAP` is required and is the only way to supply
tokens, which keeps token values out of the Lambda environment. It is a JSON
object of `{token_name: secret_id_or_arn}`; each secret's `SecretString` is the
plain token. The values are fetched with `secretsmanager:GetSecretValue` once
per cold start (and `kms:Decrypt` if the secret uses a customer-managed key). A
`default` token is required; the selector mapping below picks other named
tokens:

```
OTLP_AUTH_TOKEN_SECRET_ID_MAP={"default":"otel-collector-token","pid":"otel-collector-token-pid"}
```

`OTEL_ATTRIBUTE_AUTH_TOKEN_MAP` selects auth tokens from the resource
attributes of each `ResourceMetrics` in a request. Keys are
`resource.attribute.key=regex` selectors, values are **token names** from
`OTLP_AUTH_TOKEN_SECRET_ID_MAP`. If no selector matches, `default` is used; when
multiple selectors match, the last one wins.

The lambda groups the `ResourceMetrics` in each request by resolved token and
exports one request per token.

At startup, the lambda validates that every `OTEL_ATTRIBUTE_AUTH_TOKEN_MAP`
value exists as a key in `OTLP_AUTH_TOKEN_SECRET_ID_MAP`.

Example `OTEL_ATTRIBUTE_AUTH_TOKEN_MAP` JSON:

```json
{
  "deployment.environment.name=.*-prod": "pid"
}
```

## How it is deployed

Deploy this Lambda with the Terraform module in
[`terraform/aws_cw_metrics_stream_otlp`](../../terraform/aws_cw_metrics_stream_otlp).
That module creates the full pipeline around the function, including:

- the CloudWatch Metric Stream
- the Kinesis Firehose delivery stream
- the Lambda transformer
- the S3 sink bucket for failed records
- supporting IAM, KMS, and logging resources

Example configuration is documented in the module README:
[`terraform/aws_cw_metrics_stream_otlp/README.md`](../../terraform/aws_cw_metrics_stream_otlp/README.md).

## Local development

The Lambda source lives alongside its tests in this directory:

- `function.py`
- `function_tests.py`
- `requirements.txt`

Run the tests from the repository root with:

```bash
poetry run pytest lambdas/otel_cw_metrics_python/function_tests.py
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
`build/otel-cw-metrics-python-py3.12-arm64.zip`) and can be passed directly to the
Terraform module's `lambda_package` variable.

> **Important:** the `PYTHON_VERSION` and `ARCHITECTURE` arguments must match
> the `lambda_runtime` and `lambda_architecture` variables used in your
> Terraform configuration, otherwise the Lambda will fail to start.

<!-- markdownlint-restore -->
<!-- vale on -->
