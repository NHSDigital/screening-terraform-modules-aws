# CloudWatch Metrics to OTLP

Composes screening Terraform wrappers to stream CloudWatch metrics through a metric stream, Firehose and a Lambda OTLP exporter, for example to the ODIN observability platform.

```text
CloudWatch metric stream (opentelemetry1.0) -> Firehose -> forwarder Lambda (active alias) -> OTLP endpoint
                                                   \-> failure bucket (records the forwarder could not send)
```

The forwarder is a synchronised copy of `odin-blueprints` `lambdas/otel_cw_metrics_python` (see [`infrastructure/lambdas/otel_cw_metrics_python`](../../lambdas/otel_cw_metrics_python/README.md) for every environment variable it understands). Keep it identical to upstream so later upstream changes can be copied in unchanged.

## What this module enforces

| Control | Implementation |
| --- | --- |
| Runtime credentials | The Lambda receives Secrets Manager ARNs only and reads token values at runtime, once per cold start. Tokens never appear in Terraform state or the Lambda environment. |
| Private failure storage | The S3 wrapper enforces encryption, TLS-only access and public access blocking. Failed records expire after `failure_retention_days` (default 30). |
| Least-privilege delivery | IAM wrapper roles are scoped to the bucket, Firehose stream, forwarder and configured secrets. |
| Safe rollouts | The forwarder is published as a Lambda version and Firehose invokes its `active` alias. |
| Account-level stream | CloudWatch allows a metric stream per name per region; this module names it from context. Coordinate ownership if another team already streams metrics from the account. |

## Prerequisites

- `python3` with `pip` and network access to PyPI on the machine that runs `terraform plan` and `apply`. The module installs the forwarder's dependencies as manylinux wheels for the configured `lambda_architecture` and `python_version`, so the host operating system and Python version do not matter.
- A Secrets Manager secret for each token, containing the plain token as its `SecretString`.
- Outbound access from Lambda's public network to the OTLP endpoint. Confirm reachability from AWS egress before relying on it.

## Usage

### Minimal

```hcl
module "metrics_to_otlp" {
  source = "../../modules/cloudwatch-metrics-to-otlp"

  context = module.this.context
  name    = "otel-metrics"

  otlp_endpoint = "grpcs://otel-grpc-nonprod.monitoring.national.nhs.uk:443"
  otlp_auth_token_secret_arns = {
    default = aws_secretsmanager_secret.odin.arn
  }
  otel_resource_attributes = {
    "service.namespace"           = "bcss"
    "deployment.environment"      = "test"
    "deployment.environment.name" = "test"
  }
  include_filter = [
    { namespace = "AWS/ECS" },
    { namespace = "AWS/ApplicationELB" },
  ]
}
```

### Choosing what to stream

Always set `include_filter` (or `exclude_filter`, which is mutually exclusive). Streaming every namespace is a common source of unexpected cost, and some sources create billable custom metrics:

- Container Insights (`ECS/ContainerInsights`) and embedded-metric-format metrics create custom metrics with many dimensions. Stream them only if you use them, and then limit `metric_names`.
- Per-request or per-resource dimensions multiply the number of series. Use `keep_metrics_regex` and `exclude_metrics_regex` to drop series you will never chart.
- Request percentiles need `statistics_configuration` and add series.

Do not also stream the same metrics to another store.

### Metric names

`metric_format = "prom"` (default) rewrites CloudWatch metrics into Prometheus-style names such as `aws_ec2_cpu_utilization_average`, with dimensions as attributes. `aws` passes CloudWatch names through. Check which form the receiving dashboards expect before choosing.

## Operating notes

- Failed batches are retried by Firehose (`firehose_lambda_retries`) and then written to the failure bucket. Alarm on Lambda errors, Firehose `ExecuteProcessing.Success` below 1, and the failure bucket receiving objects. The forwarder also reports its own record counts and export duration to the destination.
- `lambda_reserved_concurrent_executions` (default 5) caps the load placed on the destination.
- A change to the Lambda code or settings publishes a new version, and the `active` alias moves to it.

<!-- vale off -->
<!-- markdownlint-disable -->
<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.13 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.42 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | 6.72.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_failure_bucket"></a> [failure\_bucket](#module\_failure\_bucket) | ../s3-bucket | n/a |
| <a name="module_firehose"></a> [firehose](#module\_firehose) | ../firehose-extended-s3 | n/a |
| <a name="module_forwarder"></a> [forwarder](#module\_forwarder) | ../lambda | n/a |
| <a name="module_iam"></a> [iam](#module\_iam) | ../iam | n/a |
| <a name="module_metric_stream"></a> [metric\_stream](#module\_metric\_stream) | ../cloudwatch-metric-stream | n/a |
| <a name="module_this"></a> [this](#module\_this) | git::https://github.com/NHSDigital/screening-terraform-modules-aws.git//infrastructure/modules/tags | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_lambda_alias.active](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_alias) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_iam_policy_document.firehose_assume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.metrics_assume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_additional_env_vars"></a> [additional\_env\_vars](#input\_additional\_env\_vars) | Extra environment variables for the forwarder, for example OTLP\_MAX\_BATCH\_BYTES. Module-managed variables take precedence. | `map(string)` | `{}` | no |
| <a name="input_additional_tag_map"></a> [additional\_tag\_map](#input\_additional\_tag\_map) | Additional key-value pairs to add to each map in `tags_as_list_of_maps`. Not added to `tags` or `id`.<br/>This is for some rare cases where resources want additional configuration of tags<br/>and therefore take a list of maps with tag key, value, and additional configuration. | `map(string)` | `{}` | no |
| <a name="input_application_role"></a> [application\_role](#input\_application\_role) | The role the application is performing | `string` | `"General"` | no |
| <a name="input_attributes"></a> [attributes](#input\_attributes) | ID element. Additional attributes (e.g. `workers` or `cluster`) to add to `id`,<br/>in the order they appear in the list. New attributes are appended to the<br/>end of the list. The elements of the list are joined by the `delimiter`<br/>and treated as a single ID element. | `list(string)` | `[]` | no |
| <a name="input_aws_region"></a> [aws\_region](#input\_aws\_region) | The AWS region | `string` | `"eu-west-2"` | no |
| <a name="input_context"></a> [context](#input\_context) | Single object for setting entire context at once.<br/>See description of individual variables for details.<br/>Leave string and numeric variables as `null` to use default value.<br/>Individual variable settings (non-null) override settings in context object,<br/>except for attributes, tags, and additional\_tag\_map, which are merged. | `any` | <pre>{<br/>  "additional_tag_map": {},<br/>  "attributes": [],<br/>  "delimiter": null,<br/>  "descriptor_formats": {},<br/>  "enabled": true,<br/>  "environment": null,<br/>  "id_length_limit": null,<br/>  "label_key_case": null,<br/>  "label_order": [],<br/>  "label_value_case": null,<br/>  "labels_as_tags": [<br/>    "unset"<br/>  ],<br/>  "name": null,<br/>  "project": null,<br/>  "regex_replace_chars": null,<br/>  "region": null,<br/>  "service": null,<br/>  "stack": null,<br/>  "tags": {},<br/>  "terraform_source": null,<br/>  "workspace": null<br/>}</pre> | no |
| <a name="input_data_classification"></a> [data\_classification](#input\_data\_classification) | Used to identify the data classification of the resource, e.g 1-5 | `string` | `"n/a"` | no |
| <a name="input_data_type"></a> [data\_type](#input\_data\_type) | The tag data\_type | `string` | `"None"` | no |
| <a name="input_delimiter"></a> [delimiter](#input\_delimiter) | Delimiter to be used between ID elements.<br/>Defaults to `-` (hyphen). Set to `""` to use no delimiter at all. | `string` | `null` | no |
| <a name="input_descriptor_formats"></a> [descriptor\_formats](#input\_descriptor\_formats) | Describe additional descriptors to be output in the `descriptors` output map.<br/>Map of maps. Keys are names of descriptors. Values are maps of the form<br/>`{<br/>    format = string<br/>    labels = list(string)<br/>}`<br/>(Type is `any` so the map values can later be enhanced to provide additional options.)<br/>`format` is a Terraform format string to be passed to the `format()` function.<br/>`labels` is a list of labels, in order, to pass to `format()` function.<br/>Label values will be normalized before being passed to `format()` so they will be<br/>identical to how they appear in `id`.<br/>Default is `{}` (`descriptors` output will be empty). | `any` | `{}` | no |
| <a name="input_enabled"></a> [enabled](#input\_enabled) | Set to false to prevent the module from creating any resources | `bool` | `null` | no |
| <a name="input_environment"></a> [environment](#input\_environment) | ID element. Usually used to indicate role, e.g. 'prd', 'dev', 'test', 'preprod', 'prod', 'uat' | `string` | `null` | no |
| <a name="input_exclude_filter"></a> [exclude\_filter](#input\_exclude\_filter) | CloudWatch metric namespaces and names to exclude. Mutually exclusive with include\_filter. | <pre>list(object({<br/>    namespace    = string<br/>    metric_names = optional(list(string), [])<br/>  }))</pre> | `[]` | no |
| <a name="input_exclude_metrics_regex"></a> [exclude\_metrics\_regex](#input\_exclude\_metrics\_regex) | Optional regular expression for final metric names to drop. | `string` | `""` | no |
| <a name="input_failure_bucket_kms_key_arn"></a> [failure\_bucket\_kms\_key\_arn](#input\_failure\_bucket\_kms\_key\_arn) | Optional customer-managed KMS key ARN for the failure bucket. When null the bucket uses SSE-S3. | `string` | `null` | no |
| <a name="input_failure_retention_days"></a> [failure\_retention\_days](#input\_failure\_retention\_days) | Days before failed records expire from the failure bucket. | `number` | `30` | no |
| <a name="input_firehose_kms_key_arn"></a> [firehose\_kms\_key\_arn](#input\_firehose\_kms\_key\_arn) | Optional customer-managed KMS key ARN for server-side encryption of the Firehose stream. The metric stream role is granted use of it. | `string` | `null` | no |
| <a name="input_firehose_lambda_buffer_interval_seconds"></a> [firehose\_lambda\_buffer\_interval\_seconds](#input\_firehose\_lambda\_buffer\_interval\_seconds) | Seconds Firehose buffers records before invoking the forwarder. | `number` | `60` | no |
| <a name="input_firehose_lambda_buffer_size_mb"></a> [firehose\_lambda\_buffer\_size\_mb](#input\_firehose\_lambda\_buffer\_size\_mb) | Buffer size in MiB for each forwarder invocation. Lambda accepts 6 MB per synchronous invocation. | `number` | `1` | no |
| <a name="input_firehose_lambda_retries"></a> [firehose\_lambda\_retries](#input\_firehose\_lambda\_retries) | Times Firehose retries the forwarder for records it marks as failed, before writing them to the failure bucket. | `number` | `3` | no |
| <a name="input_forwarder_log_kms_key_arn"></a> [forwarder\_log\_kms\_key\_arn](#input\_forwarder\_log\_kms\_key\_arn) | Optional customer-managed KMS key ARN for the forwarder's log group. Its policy must allow the CloudWatch Logs service. | `string` | `null` | no |
| <a name="input_forwarder_log_retention_days"></a> [forwarder\_log\_retention\_days](#input\_forwarder\_log\_retention\_days) | Retention in days of the forwarder's log group. | `number` | `30` | no |
| <a name="input_id_length_limit"></a> [id\_length\_limit](#input\_id\_length\_limit) | Limit `id` to this many characters (minimum 6).<br/>Set to `0` for unlimited length.<br/>Set to `null` for keep the existing setting, which defaults to `0`.<br/>Does not affect `id_full`. | `number` | `null` | no |
| <a name="input_include_filter"></a> [include\_filter](#input\_include\_filter) | CloudWatch metric namespaces and names to stream. Mutually exclusive with exclude\_filter. Prefer an include list: streaming every namespace is a common source of unexpected cost. | <pre>list(object({<br/>    namespace    = string<br/>    metric_names = optional(list(string), [])<br/>  }))</pre> | `[]` | no |
| <a name="input_keep_metrics_regex"></a> [keep\_metrics\_regex](#input\_keep\_metrics\_regex) | Optional regular expression; only final metric names matching it are forwarded. | `string` | `""` | no |
| <a name="input_label_key_case"></a> [label\_key\_case](#input\_label\_key\_case) | Controls the letter case of the `tags` keys (label names) for tags generated by this module.<br/>Does not affect keys of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper`.<br/>Default value: `title`. | `string` | `null` | no |
| <a name="input_label_order"></a> [label\_order](#input\_label\_order) | The order in which the labels (ID elements) appear in the `id`.<br/>Defaults to ["namespace", "environment", "stage", "name", "attributes"].<br/>You can omit any of the 6 labels ("tenant" is the 6th), but at least one must be present. | `list(string)` | `null` | no |
| <a name="input_label_value_case"></a> [label\_value\_case](#input\_label\_value\_case) | Controls the letter case of ID elements (labels) as included in `id`,<br/>set as tag values, and output by this module individually.<br/>Does not affect values of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper` and `none` (no transformation).<br/>Set this to `title` and set `delimiter` to `""` to yield Pascal Case IDs.<br/>Default value: `lower`. | `string` | `null` | no |
| <a name="input_labels_as_tags"></a> [labels\_as\_tags](#input\_labels\_as\_tags) | Set of labels (ID elements) to include as tags in the `tags` output.<br/>Default is to include all labels.<br/>Tags with empty values will not be included in the `tags` output.<br/>Set to `[]` to suppress all generated tags.<br/>**Notes:**<br/>  The value of the `name` tag, if included, will be the `id`, not the `name`.<br/>  Unlike other `null-label` inputs, the initial setting of `labels_as_tags` cannot be<br/>  changed in later chained modules. Attempts to change it will be silently ignored. | `set(string)` | <pre>[<br/>  "default"<br/>]</pre> | no |
| <a name="input_lambda_architecture"></a> [lambda\_architecture](#input\_lambda\_architecture) | Instruction set architecture of the forwarder. | `string` | `"arm64"` | no |
| <a name="input_lambda_memory_size"></a> [lambda\_memory\_size](#input\_lambda\_memory\_size) | Forwarder memory in MB. | `number` | `512` | no |
| <a name="input_lambda_reserved_concurrent_executions"></a> [lambda\_reserved\_concurrent\_executions](#input\_lambda\_reserved\_concurrent\_executions) | Reserved concurrency for the forwarder, which also caps the load placed on the OTLP endpoint. Use -1 for no reservation. | `number` | `5` | no |
| <a name="input_lambda_timeout"></a> [lambda\_timeout](#input\_lambda\_timeout) | Maximum forwarder execution time in seconds. Firehose waits up to five minutes for a synchronous processor. | `number` | `300` | no |
| <a name="input_metric_format"></a> [metric\_format](#input\_metric\_format) | Forwarder output format: prom rewrites names into Prometheus-style series, aws passes CloudWatch names through. | `string` | `"prom"` | no |
| <a name="input_metric_stream_output_format"></a> [metric\_stream\_output\_format](#input\_metric\_stream\_output\_format) | Format written by CloudWatch Metric Streams to Firehose. The forwarder requires opentelemetry1.0. | `string` | `"opentelemetry1.0"` | no |
| <a name="input_name"></a> [name](#input\_name) | ID element. Usually the component or solution name, e.g. 'app' or 'jenkins'.<br/>This is the only ID element not also included as a `tag`.<br/>The "name" tag is set to the full `id` string. There is no tag with the value of the `name` input. | `string` | `null` | no |
| <a name="input_on_off_pattern"></a> [on\_off\_pattern](#input\_on\_off\_pattern) | Used to turn resources on and off based on a time pattern | `string` | `"n/a"` | no |
| <a name="input_otel_attribute_auth_token_map"></a> [otel\_attribute\_auth\_token\_map](#input\_otel\_attribute\_auth\_token\_map) | Optional map from `resource.attribute=regex` selectors to token names in otlp\_auth\_token\_secret\_arns. | `map(string)` | `{}` | no |
| <a name="input_otel_resource_attributes"></a> [otel\_resource\_attributes](#input\_otel\_resource\_attributes) | Resource attributes added to every forwarded metric, for example { "service.namespace" = "bcss", "deployment.environment" = "test" }. | `map(string)` | `{}` | no |
| <a name="input_otlp_auth_token_secret_arns"></a> [otlp\_auth\_token\_secret\_arns](#input\_otlp\_auth\_token\_secret\_arns) | Map of token names to Secrets Manager secret ARNs. The forwarder reads the values at runtime (once per cold start), so they never appear in Terraform state or the Lambda environment. The default token name is required. | `map(string)` | n/a | yes |
| <a name="input_otlp_endpoint"></a> [otlp\_endpoint](#input\_otlp\_endpoint) | OTLP collector endpoint, including scheme and port, for example grpcs://otel-grpc-nonprod.monitoring.national.nhs.uk:443. | `string` | n/a | yes |
| <a name="input_otlp_protocol"></a> [otlp\_protocol](#input\_otlp\_protocol) | OTLP transport protocol used by the forwarder. | `string` | `"grpc"` | no |
| <a name="input_owner"></a> [owner](#input\_owner) | The name and or NHS.net email address of the service owner | `string` | `"None"` | no |
| <a name="input_project"></a> [project](#input\_project) | ID element. A project identifier, indicating the name or role of the project the resource is for, such as `website` or `api` | `string` | `null` | no |
| <a name="input_public_facing"></a> [public\_facing](#input\_public\_facing) | Whether this resource is public facing | `bool` | `false` | no |
| <a name="input_python_version"></a> [python\_version](#input\_python\_version) | Python runtime used by the metrics forwarder. Its dependencies are built for this version. | `string` | `"python3.12"` | no |
| <a name="input_regex_replace_chars"></a> [regex\_replace\_chars](#input\_regex\_replace\_chars) | Terraform regular expression (regex) string.<br/>Characters matching the regex will be removed from the ID elements.<br/>If not set, `"/[^a-zA-Z0-9-]/"` is used to remove all characters other than hyphens, letters and digits. | `string` | `null` | no |
| <a name="input_region"></a> [region](#input\_region) | ID element \_(Rarely used, not included by default)\_.  Usually an abbreviation of the selected AWS region e.g. 'uw2', 'ew2' or 'gbl' for resources like IAM roles that have no region | `string` | `null` | no |
| <a name="input_s3_prefix"></a> [s3\_prefix](#input\_s3\_prefix) | Prefix for records written to the failure bucket. | `string` | `"failed-records/"` | no |
| <a name="input_secret_kms_key_arns"></a> [secret\_kms\_key\_arns](#input\_secret\_kms\_key\_arns) | Customer-managed KMS key ARNs that encrypt the configured secrets. Not needed for the default aws/secretsmanager key. | `list(string)` | `[]` | no |
| <a name="input_service"></a> [service](#input\_service) | ID element. Usually an abbreviation of your service directorate name, e.g. 'bcss' or 'csms', to help ensure generated IDs are globally unique | `string` | `null` | no |
| <a name="input_service_category"></a> [service\_category](#input\_service\_category) | The tag service\_category | `string` | `"n/a"` | no |
| <a name="input_stack"></a> [stack](#input\_stack) | ID element. The name of the stack/component, e.g. `database`, `web`, `waf`, `eks` | `string` | `null` | no |
| <a name="input_statistics_configuration"></a> [statistics\_configuration](#input\_statistics\_configuration) | Optional additional statistics (for example p95) and the metrics they apply to. | <pre>list(object({<br/>    additional_statistics = list(string)<br/>    include_metric = list(object({<br/>      metric_name = string<br/>      namespace   = string<br/>    }))<br/>  }))</pre> | `[]` | no |
| <a name="input_tag_version"></a> [tag\_version](#input\_tag\_version) | Used to identify the tagging version in use | `string` | `"1.0"` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Additional tags (e.g. `{'BusinessUnit': 'XYZ'}`).<br/>Neither the tag keys nor the tag values will be modified by this module. | `map(string)` | `{}` | no |
| <a name="input_terraform_source"></a> [terraform\_source](#input\_terraform\_source) | Source location to record in the Terraform\_source tag. Defaults to the caller module path when not set. | `string` | `null` | no |
| <a name="input_tool"></a> [tool](#input\_tool) | The tool used to deploy the resource | `string` | `"Terraform"` | no |
| <a name="input_workspace"></a> [workspace](#input\_workspace) | ID element. The Terraform workspace, to help ensure generated IDs are unique across workspaces | `string` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_failure_bucket_arn"></a> [failure\_bucket\_arn](#output\_failure\_bucket\_arn) | ARN of the private S3 bucket used by Firehose for retained and failed records. |
| <a name="output_firehose_arn"></a> [firehose\_arn](#output\_firehose\_arn) | ARN of the Firehose delivery stream. |
| <a name="output_firehose_delivery_stream_name"></a> [firehose\_delivery\_stream\_name](#output\_firehose\_delivery\_stream\_name) | Name of the Firehose delivery stream, for alarms on its metrics. |
| <a name="output_forwarder_function_name"></a> [forwarder\_function\_name](#output\_forwarder\_function\_name) | Name of the OTLP metrics forwarder Lambda. |
| <a name="output_forwarder_lambda_arn"></a> [forwarder\_lambda\_arn](#output\_forwarder\_lambda\_arn) | ARN of the OTLP metrics forwarder Lambda. |
| <a name="output_forwarder_log_group_name"></a> [forwarder\_log\_group\_name](#output\_forwarder\_log\_group\_name) | Name of the forwarder's log group. |
| <a name="output_metric_stream_arn"></a> [metric\_stream\_arn](#output\_metric\_stream\_arn) | ARN of the CloudWatch metric stream. |
| <a name="output_metric_stream_name"></a> [metric\_stream\_name](#output\_metric\_stream\_name) | Name of the CloudWatch metric stream. |
<!-- END_TF_DOCS -->
<!-- markdownlint-restore -->
<!-- vale on -->
