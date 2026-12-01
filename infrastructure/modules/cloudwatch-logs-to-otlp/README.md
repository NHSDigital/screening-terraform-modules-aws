# CloudWatch Logs to OTLP

Composes screening Terraform wrappers to forward existing and future CloudWatch log groups through Firehose and a Lambda OTLP exporter, for example to the ODIN observability platform.

```text
log groups -> subscription filters -> Firehose -> forwarder Lambda (active alias) -> OTLP endpoint
                                         \-> failure bucket (records the forwarder could not send)
new log groups -> EventBridge CreateLogGroup -> controller Lambda -> subscription filter
```

The forwarder is a synchronised copy of `odin-blueprints` `lambdas/otel_cw_logs_python` (see [`infrastructure/lambdas/otel_cw_logs_python`](../../lambdas/otel_cw_logs_python/README.md) for every environment variable it understands). Keep it identical to upstream so later upstream changes can be copied in unchanged.

## What this module enforces

| Control | Implementation |
| --- | --- |
| Runtime credentials | The Lambda receives Secrets Manager ARNs only and reads token values at runtime, once per cold start. Tokens never appear in Terraform state or the Lambda environment, and rotating one needs no apply. |
| Private failure storage | The S3 wrapper enforces encryption, TLS-only access and public access blocking. Failed records expire after `failure_retention_days` (default 30). |
| Least-privilege delivery | IAM wrapper roles are scoped to the bucket, Firehose stream, forwarder and configured secrets. |
| No feedback loop | The forwarder's and enrolment controller's own log groups are never subscribed. |
| One subscription per group | Every subscription filter, whether created by Terraform or by the controller, uses one name (`subscription_filter_name`), so a group is never forwarded twice. CloudWatch Logs allows only two filters per log group. |
| Safe rollouts | The forwarder is published as a Lambda version and Firehose invokes its `active` alias. |
| Redaction before egress | Optional rules redact, hash or remove values before logs leave the account. Invalid rules stop the forwarder rather than forwarding unredacted logs. |
| Existing and future groups | Existing groups are discovered by prefix at plan time. An EventBridge rule enrols groups created later. |

## Prerequisites

- `python3` with `pip` and network access to PyPI on the machine that runs `terraform plan` and `apply`. The module installs the forwarder's dependencies (`grpcio`, `protobuf`, `opentelemetry-proto`) as manylinux wheels for the configured `lambda_architecture` and `python_version`, so the host operating system and Python version do not matter.
- A Secrets Manager secret for each token, containing the plain token as its `SecretString`. Create the secret container with Terraform and set its value outside Terraform if you want the token kept out of state entirely.
- Outbound access from Lambda's public network to the OTLP endpoint. The forwarder runs outside a VPC. Confirm reachability from AWS egress (not only from a workstation) before relying on it: send a test record and check for `401` rather than a timeout.

## Usage

### Minimal

```hcl
module "logs_to_otlp" {
  source = "../../modules/cloudwatch-logs-to-otlp"

  context = module.this.context
  name    = "otel-logs"

  otlp_endpoint = "grpcs://otel-grpc-nonprod.monitoring.national.nhs.uk:443"
  otlp_auth_token_secret_arns = {
    default = aws_secretsmanager_secret.odin.arn
  }
  log_group_prefixes = ["/aws/lambda/my-service-"]
}
```

### With resource attributes derived from log group names

`log_group_regexes` are tried in order and the first match wins. A double underscore stands for a dot in a group name, so `service__name` sets `service.name`. `otel_resource_attributes` take precedence over extracted values.

```hcl
module "logs_to_otlp" {
  source = "../../modules/cloudwatch-logs-to-otlp"

  context = module.this.context
  name    = "otel-logs"

  otlp_endpoint = "grpcs://otel-grpc-nonprod.monitoring.national.nhs.uk:443"
  otlp_auth_token_secret_arns = { default = aws_secretsmanager_secret.odin.arn }

  log_group_prefixes = ["/bcss/", "/aws/ecs/", "/aws/lambda/"]

  otel_resource_attributes = {
    "service.namespace"           = "bcss"
    "deployment.environment"      = "test"
    "deployment.environment.name" = "test"
  }

  log_group_regexes = [
    "^/bcss/[^/]+/(?P<bcss__stack>[^/]+)/(?P<bcss__workspace>[^/]+)/(?P<service__name>[^/]+)$",
    "^/aws/(?:lambda|ecs)/(?P<service__name>.+)$",
  ]
  log_group_resource_attributes = {
    "^/aws/lambda/" = "cloud.platform=aws_lambda"
    "^/aws/ecs/"    = "cloud.platform=aws_ecs"
  }
}
```

### Filtering high-volume logs

Forward only what is useful. Prefix-specific filter patterns use the longest matching prefix, and exclusions are regular expressions scoped to a prefix. Keep VPC flow logs, load balancer access logs and similar high-volume data in S3 and query them with Athena; if you do forward flow logs, forward only rejected traffic.

```hcl
  log_group_prefixes = ["/bcss/", "/bcss/test/shared/default/vpc/", "/aws/lambda/"]

  prefix_filter_patterns = {
    "/bcss/test/shared/default/vpc/" = "[version, account, eni, source, destination, srcport, destport, protocol, packets, bytes, windowstart, windowend, action=\"REJECT\", flowlogstatus]"
  }
  prefix_exclude_regexes = {
    "/aws/lambda/" = ["^/aws/lambda/aws-controltower-"]
  }
  exclude_log_group_names = ["NHSDAudit_trail_log_group"]
```

### Multiple tokens

```hcl
  otlp_auth_token_secret_arns = {
    default = aws_secretsmanager_secret.odin.arn
    pid     = aws_secretsmanager_secret.odin_pid.arn
  }
  log_group_auth_token_map = { "^/bcss/.*/bcss-web$" = "pid" }
```

## Sensitive data

CloudWatch log groups can contain personal or patient-identifiable data, and everything this module forwards leaves the account. **Assume application logs contain it until you have shown otherwise**, and decide before forwarding to a shared platform:

1. **Classify the sources.** Infrastructure logs (Lambda platform lines, Network Firewall alerts) rarely hold personal data. Application logs (web, letters, integrations) often do. Record the decision and who signed it off.
2. **Prefer not forwarding** groups that must not leave the account. Exclude them with `prefix_exclude_regexes` or `exclude_log_group_names`.
3. **Redact what you do forward** with `log_redaction_config`, which runs before attributes are extracted. Rules have a `regex` (raw text) or `path` (JSONPath into JSON lines), an action (`redact`, `hash`, or `remove` for paths) and an optional `log_group` regex to scope them:

   ```hcl
   log_redaction_config = [
     { regex = "\\b[0-9]{3} ?[0-9]{3} ?[0-9]{4}\\b", replacement = "[NHS_NUMBER]", log_group = "^/bcss/.*/(bcss-web|letter-service)$" },
     { path = "$.headers.authorization", action = "remove" },
   ]
   hash_salt = var.odin_hash_salt # treat as a secret
   ```

   A ten-digit pattern also matches other numbers such as epoch timestamps, so scope it to the groups that need it. Hashing low-entropy identifiers without a secret salt can be reversed by brute force, and a salted hash is pseudonymisation, not anonymisation. Prefer `redact` unless you need to correlate records. Test rules against real samples before enabling them.
4. **The failure bucket holds unredacted payloads.** Records that could not be forwarded are stored as received. The bucket is encrypted, private and expires its contents after `failure_retention_days`; treat it with the sensitivity of the source logs and restrict who can read it.
5. **If it turns out no personal data is logged,** leave `log_redaction_config` unset. The forwarder does not log message bodies or tokens either way.

Lambda environments are limited to 4 KB, which the module checks at plan time. For larger rule sets put the JSON rules in a file inside a Lambda layer and set `lambda_layers` and `log_redaction_config_file`.

## Operating notes

- **Cost.** Every forwarded log line is ingested by CloudWatch Logs, Firehose and the destination. Shorten CloudWatch retention on groups that are also forwarded rather than keeping both for long.
- **Delivery failures.** The forwarder logs `OTLP endpoint rejected N log records` when the endpoint answers 200 but rejects some records. Failed batches are retried by Firehose (`firehose_lambda_retries`) and then written to the failure bucket. Alarm on Lambda errors, Firehose `ExecuteProcessing.Success` below 1, and the failure bucket receiving objects. Entries replayed late may be refused by the destination, so replay soon after a failure.
- **Throughput.** `lambda_reserved_concurrent_executions` (default 5) caps the load placed on the destination. Raise it if Firehose reports throttling, and lower `firehose_lambda_buffer_size_mb` if invocations approach Lambda's 6 MB payload limit.
- **Subscription limit.** If another team already uses a log group's second subscription filter, enrolment of that group fails. Exclude such groups.
- **Customer-managed keys.** If `firehose_kms_key_arn` is set the CloudWatch Logs delivery role is granted use of the key. Log groups encrypted with a customer-managed key need no extra grants, as subscriptions deliver decrypted data.
- **Upgrading the forwarder.** A change to the Lambda code or settings publishes a new version, and the `active` alias moves to it.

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
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_existing_group_subscriptions"></a> [existing\_group\_subscriptions](#module\_existing\_group\_subscriptions) | ../cloudwatch-log-subscription-filter | n/a |
| <a name="module_failure_bucket"></a> [failure\_bucket](#module\_failure\_bucket) | ../s3-bucket | n/a |
| <a name="module_firehose"></a> [firehose](#module\_firehose) | ../firehose-extended-s3 | n/a |
| <a name="module_forwarder"></a> [forwarder](#module\_forwarder) | ../lambda | n/a |
| <a name="module_future_group_subscriptions"></a> [future\_group\_subscriptions](#module\_future\_group\_subscriptions) | ../cloudwatch-log-subscription-controller | n/a |
| <a name="module_iam"></a> [iam](#module\_iam) | ../iam | n/a |
| <a name="module_subscription_dlq"></a> [subscription\_dlq](#module\_subscription\_dlq) | ../sqs | n/a |
| <a name="module_this"></a> [this](#module\_this) | git::https://github.com/NHSDigital/screening-terraform-modules-aws.git//infrastructure/modules/tags | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_lambda_alias.active](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_alias) | resource |
| [terraform_data.validations](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_cloudwatch_log_groups.existing](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/cloudwatch_log_groups) | data source |
| [aws_iam_policy_document.firehose_assume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
| [aws_iam_policy_document.logs_assume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document) | data source |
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
| <a name="input_exclude_log_group_names"></a> [exclude\_log\_group\_names](#input\_exclude\_log\_group\_names) | Exact log group names that are never subscribed. The forwarder's and enrolment controller's own log groups are always excluded, because forwarding them would create a feedback loop. | `list(string)` | `[]` | no |
| <a name="input_failure_bucket_kms_key_arn"></a> [failure\_bucket\_kms\_key\_arn](#input\_failure\_bucket\_kms\_key\_arn) | Optional customer-managed KMS key ARN for the failure bucket. When null the bucket uses SSE-S3. | `string` | `null` | no |
| <a name="input_failure_retention_days"></a> [failure\_retention\_days](#input\_failure\_retention\_days) | Days before failed records expire from the failure bucket. They hold the original, unredacted log payload, so keep this short. | `number` | `30` | no |
| <a name="input_filter_pattern"></a> [filter\_pattern](#input\_filter\_pattern) | Default CloudWatch Logs filter pattern for prefixes without an explicit pattern. | `string` | `""` | no |
| <a name="input_firehose_kms_key_arn"></a> [firehose\_kms\_key\_arn](#input\_firehose\_kms\_key\_arn) | Optional customer-managed KMS key ARN for server-side encryption of the Firehose stream. The CloudWatch Logs delivery role is granted use of it. | `string` | `null` | no |
| <a name="input_firehose_lambda_buffer_interval_seconds"></a> [firehose\_lambda\_buffer\_interval\_seconds](#input\_firehose\_lambda\_buffer\_interval\_seconds) | Seconds Firehose buffers records before invoking the forwarder. | `number` | `60` | no |
| <a name="input_firehose_lambda_buffer_size_mb"></a> [firehose\_lambda\_buffer\_size\_mb](#input\_firehose\_lambda\_buffer\_size\_mb) | Buffer size in MiB for each forwarder invocation. Keep it small: records can expand after processing and Lambda accepts 6 MB per synchronous invocation. | `number` | `0.256` | no |
| <a name="input_firehose_lambda_retries"></a> [firehose\_lambda\_retries](#input\_firehose\_lambda\_retries) | Times Firehose retries the forwarder for records it marks as failed, before writing them to the failure bucket. | `number` | `3` | no |
| <a name="input_forwarder_log_kms_key_arn"></a> [forwarder\_log\_kms\_key\_arn](#input\_forwarder\_log\_kms\_key\_arn) | Optional customer-managed KMS key ARN for the forwarder and controller log groups. Its policy must allow the CloudWatch Logs service. | `string` | `null` | no |
| <a name="input_forwarder_log_retention_days"></a> [forwarder\_log\_retention\_days](#input\_forwarder\_log\_retention\_days) | Retention in days of the forwarder and enrolment controller log groups. | `number` | `30` | no |
| <a name="input_hash_salt"></a> [hash\_salt](#input\_hash\_salt) | Default salt for `hash` redaction rules that do not set their own. Visible to anyone who can read the Lambda configuration, so treat hashing of low-entropy identifiers such as NHS numbers as pseudonymisation, not anonymisation. | `string` | `null` | no |
| <a name="input_id_length_limit"></a> [id\_length\_limit](#input\_id\_length\_limit) | Limit `id` to this many characters (minimum 6).<br/>Set to `0` for unlimited length.<br/>Set to `null` for keep the existing setting, which defaults to `0`.<br/>Does not affect `id_full`. | `number` | `null` | no |
| <a name="input_label_key_case"></a> [label\_key\_case](#input\_label\_key\_case) | Controls the letter case of the `tags` keys (label names) for tags generated by this module.<br/>Does not affect keys of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper`.<br/>Default value: `title`. | `string` | `null` | no |
| <a name="input_label_order"></a> [label\_order](#input\_label\_order) | The order in which the labels (ID elements) appear in the `id`.<br/>Defaults to ["namespace", "environment", "stage", "name", "attributes"].<br/>You can omit any of the 6 labels ("tenant" is the 6th), but at least one must be present. | `list(string)` | `null` | no |
| <a name="input_label_value_case"></a> [label\_value\_case](#input\_label\_value\_case) | Controls the letter case of ID elements (labels) as included in `id`,<br/>set as tag values, and output by this module individually.<br/>Does not affect values of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper` and `none` (no transformation).<br/>Set this to `title` and set `delimiter` to `""` to yield Pascal Case IDs.<br/>Default value: `lower`. | `string` | `null` | no |
| <a name="input_labels_as_tags"></a> [labels\_as\_tags](#input\_labels\_as\_tags) | Set of labels (ID elements) to include as tags in the `tags` output.<br/>Default is to include all labels.<br/>Tags with empty values will not be included in the `tags` output.<br/>Set to `[]` to suppress all generated tags.<br/>**Notes:**<br/>  The value of the `name` tag, if included, will be the `id`, not the `name`.<br/>  Unlike other `null-label` inputs, the initial setting of `labels_as_tags` cannot be<br/>  changed in later chained modules. Attempts to change it will be silently ignored. | `set(string)` | <pre>[<br/>  "default"<br/>]</pre> | no |
| <a name="input_lambda_architecture"></a> [lambda\_architecture](#input\_lambda\_architecture) | Instruction set architecture of the forwarder. | `string` | `"arm64"` | no |
| <a name="input_lambda_layers"></a> [lambda\_layers](#input\_lambda\_layers) | Lambda layer ARNs to attach to the forwarder, for example a layer carrying the redaction rules file. | `list(string)` | `[]` | no |
| <a name="input_lambda_memory_size"></a> [lambda\_memory\_size](#input\_lambda\_memory\_size) | Forwarder memory in MB. | `number` | `512` | no |
| <a name="input_lambda_reserved_concurrent_executions"></a> [lambda\_reserved\_concurrent\_executions](#input\_lambda\_reserved\_concurrent\_executions) | Reserved concurrency for the forwarder, which also caps the load placed on the OTLP endpoint. Use -1 for no reservation. | `number` | `5` | no |
| <a name="input_lambda_timeout"></a> [lambda\_timeout](#input\_lambda\_timeout) | Maximum forwarder execution time in seconds. Firehose waits up to five minutes for a synchronous processor. | `number` | `300` | no |
| <a name="input_log_group_auth_token_map"></a> [log\_group\_auth\_token\_map](#input\_log\_group\_auth\_token\_map) | Optional map from log-group regular expressions to token names in otlp\_auth\_token\_secret\_arns. | `map(string)` | `{}` | no |
| <a name="input_log_group_prefixes"></a> [log\_group\_prefixes](#input\_log\_group\_prefixes) | Non-empty list of log-group prefixes to subscribe, both for discovered existing groups and future groups. | `list(string)` | n/a | yes |
| <a name="input_log_group_regexes"></a> [log\_group\_regexes](#input\_log\_group\_regexes) | Ordered regular expressions with named groups applied to the log group name; the first match wins. Use a double underscore for a dot, so (?P<service\_\_name>...) sets service.name. | `list(string)` | `[]` | no |
| <a name="input_log_group_resource_attributes"></a> [log\_group\_resource\_attributes](#input\_log\_group\_resource\_attributes) | Map from log-group regular expressions to `key=value,key=value` resource attributes, for example { "^/aws/lambda/" = "cloud.platform=aws\_lambda" }. | `map(string)` | `{}` | no |
| <a name="input_log_line_json_paths"></a> [log\_line\_json\_paths](#input\_log\_line\_json\_paths) | Extracts record attributes from JSON log lines, as `attr=path,attr=path` or a JSON array of { attr, path, log\_group } objects, for example severity.text=level. | `string` | `""` | no |
| <a name="input_log_line_regex"></a> [log\_line\_regex](#input\_log\_line\_regex) | Regular expression with named groups that extracts record attributes from each log message. Either a single pattern or a JSON array of { regex, log\_group } objects. | `string` | `""` | no |
| <a name="input_log_redaction_config"></a> [log\_redaction\_config](#input\_log\_redaction\_config) | Rules that redact, hash or remove sensitive values from each log message before it leaves the account,<br/>as a list of rule objects or a JSON string. Each rule has a `regex` (raw text) or `path` (JSONPath into a<br/>JSON log line), an `action` (redact, hash, or remove for path rules) and an optional `log_group` regular<br/>expression. Invalid configuration stops the forwarder rather than forwarding unredacted logs. See<br/>lambdas/otel\_cw\_logs\_python/README.md. Lambda environments are limited to 4 KB, so use<br/>log\_redaction\_config\_file with a layer for larger configurations. | `any` | `null` | no |
| <a name="input_log_redaction_config_file"></a> [log\_redaction\_config\_file](#input\_log\_redaction\_config\_file) | Path of a redaction rules JSON file inside the Lambda, for example /opt/redaction.json from a layer. Mutually exclusive with log\_redaction\_config. | `string` | `null` | no |
| <a name="input_name"></a> [name](#input\_name) | ID element. Usually the component or solution name, e.g. 'app' or 'jenkins'.<br/>This is the only ID element not also included as a `tag`.<br/>The "name" tag is set to the full `id` string. There is no tag with the value of the `name` input. | `string` | `null` | no |
| <a name="input_on_off_pattern"></a> [on\_off\_pattern](#input\_on\_off\_pattern) | Used to turn resources on and off based on a time pattern | `string` | `"n/a"` | no |
| <a name="input_otel_attribute_auth_token_map"></a> [otel\_attribute\_auth\_token\_map](#input\_otel\_attribute\_auth\_token\_map) | Optional map from `resource.attribute=regex` selectors to token names in otlp\_auth\_token\_secret\_arns. Applied after log-group selection, so it can override it. | `map(string)` | `{}` | no |
| <a name="input_otel_resource_attributes"></a> [otel\_resource\_attributes](#input\_otel\_resource\_attributes) | Resource attributes added to every forwarded log record, for example { "service.namespace" = "bcss", "deployment.environment" = "test" }. These take precedence over attributes extracted from log group names. | `map(string)` | `{}` | no |
| <a name="input_otlp_auth_token_secret_arns"></a> [otlp\_auth\_token\_secret\_arns](#input\_otlp\_auth\_token\_secret\_arns) | Map of token names to Secrets Manager secret ARNs. The forwarder reads the values at runtime (once per cold start), so they never appear in Terraform state or the Lambda environment. The default token name is required. | `map(string)` | n/a | yes |
| <a name="input_otlp_endpoint"></a> [otlp\_endpoint](#input\_otlp\_endpoint) | OTLP collector endpoint, including scheme and port, for example grpcs://otel-grpc-nonprod.monitoring.national.nhs.uk:443. | `string` | n/a | yes |
| <a name="input_otlp_log_batch_details"></a> [otlp\_log\_batch\_details](#input\_otlp\_log\_batch\_details) | Temporarily log which log groups are in each OTLP request, to check batching. Message bodies and tokens are never logged. When null the forwarder default (false) applies. | `bool` | `null` | no |
| <a name="input_otlp_protocol"></a> [otlp\_protocol](#input\_otlp\_protocol) | OTLP transport protocol used by the forwarder. | `string` | `"grpc"` | no |
| <a name="input_owner"></a> [owner](#input\_owner) | The name and or NHS.net email address of the service owner | `string` | `"None"` | no |
| <a name="input_prefix_exclude_regexes"></a> [prefix\_exclude\_regexes](#input\_prefix\_exclude\_regexes) | Optional regular expressions keyed by prefix to exclude matching log-group names. | `map(list(string))` | `{}` | no |
| <a name="input_prefix_filter_patterns"></a> [prefix\_filter\_patterns](#input\_prefix\_filter\_patterns) | Optional CloudWatch Logs filter patterns keyed by prefix; the longest matching prefix wins. For example, a prefix for VPC flow logs can use a pattern that forwards only REJECT records. | `map(string)` | `{}` | no |
| <a name="input_project"></a> [project](#input\_project) | ID element. A project identifier, indicating the name or role of the project the resource is for, such as `website` or `api` | `string` | `null` | no |
| <a name="input_public_facing"></a> [public\_facing](#input\_public\_facing) | Whether this resource is public facing | `bool` | `false` | no |
| <a name="input_python_version"></a> [python\_version](#input\_python\_version) | Python runtime used by the forwarder and subscription controller. The forwarder's dependencies are built for this version. | `string` | `"python3.12"` | no |
| <a name="input_rate_limit"></a> [rate\_limit](#input\_rate\_limit) | Maximum OTLP pushes per second. When null, pushes are not rate limited. | `number` | `null` | no |
| <a name="input_regex_replace_chars"></a> [regex\_replace\_chars](#input\_regex\_replace\_chars) | Terraform regular expression (regex) string.<br/>Characters matching the regex will be removed from the ID elements.<br/>If not set, `"/[^a-zA-Z0-9-]/"` is used to remove all characters other than hyphens, letters and digits. | `string` | `null` | no |
| <a name="input_region"></a> [region](#input\_region) | ID element \_(Rarely used, not included by default)\_.  Usually an abbreviation of the selected AWS region e.g. 'uw2', 'ew2' or 'gbl' for resources like IAM roles that have no region | `string` | `null` | no |
| <a name="input_s3_prefix"></a> [s3\_prefix](#input\_s3\_prefix) | Prefix for records written to the failure bucket. | `string` | `"failed-records/"` | no |
| <a name="input_secret_kms_key_arns"></a> [secret\_kms\_key\_arns](#input\_secret\_kms\_key\_arns) | Customer-managed KMS key ARNs that encrypt the configured secrets. Not needed for the default aws/secretsmanager key. | `list(string)` | `[]` | no |
| <a name="input_service"></a> [service](#input\_service) | ID element. Usually an abbreviation of your service directorate name, e.g. 'bcss' or 'csms', to help ensure generated IDs are globally unique | `string` | `null` | no |
| <a name="input_service_category"></a> [service\_category](#input\_service\_category) | The tag service\_category | `string` | `"n/a"` | no |
| <a name="input_stack"></a> [stack](#input\_stack) | ID element. The name of the stack/component, e.g. `database`, `web`, `waf`, `eks` | `string` | `null` | no |
| <a name="input_subscribe_future_log_groups"></a> [subscribe\_future\_log\_groups](#input\_subscribe\_future\_log\_groups) | Whether to enrol future matching log groups through an EventBridge rule on CreateLogGroup events. | `bool` | `true` | no |
| <a name="input_tag_version"></a> [tag\_version](#input\_tag\_version) | Used to identify the tagging version in use | `string` | `"1.0"` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Additional tags (e.g. `{'BusinessUnit': 'XYZ'}`).<br/>Neither the tag keys nor the tag values will be modified by this module. | `map(string)` | `{}` | no |
| <a name="input_terraform_source"></a> [terraform\_source](#input\_terraform\_source) | Source location to record in the Terraform\_source tag. Defaults to the caller module path when not set. | `string` | `null` | no |
| <a name="input_tool"></a> [tool](#input\_tool) | The tool used to deploy the resource | `string` | `"Terraform"` | no |
| <a name="input_workspace"></a> [workspace](#input\_workspace) | ID element. The Terraform workspace, to help ensure generated IDs are unique across workspaces | `string` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_existing_subscription_filter_names"></a> [existing\_subscription\_filter\_names](#output\_existing\_subscription\_filter\_names) | Map of discovered log-group names to their subscription-filter names. |
| <a name="output_failure_bucket_arn"></a> [failure\_bucket\_arn](#output\_failure\_bucket\_arn) | ARN of the private S3 bucket used by Firehose for retained and failed records. |
| <a name="output_failure_bucket_id"></a> [failure\_bucket\_id](#output\_failure\_bucket\_id) | Name of the failure bucket. |
| <a name="output_firehose_arn"></a> [firehose\_arn](#output\_firehose\_arn) | ARN of the CloudWatch Logs Firehose delivery stream. |
| <a name="output_forwarder_function_name"></a> [forwarder\_function\_name](#output\_forwarder\_function\_name) | Name of the OTLP forwarder Lambda. |
| <a name="output_forwarder_lambda_arn"></a> [forwarder\_lambda\_arn](#output\_forwarder\_lambda\_arn) | ARN of the OTLP forwarder Lambda. |
| <a name="output_forwarder_log_group_name"></a> [forwarder\_log\_group\_name](#output\_forwarder\_log\_group\_name) | Name of the forwarder's log group. It is excluded from forwarding. |
| <a name="output_future_subscription_event_rule_arn"></a> [future\_subscription\_event\_rule\_arn](#output\_future\_subscription\_event\_rule\_arn) | ARN of the EventBridge rule used for future log groups, or null when future enrolment is disabled. |
| <a name="output_subscribed_log_groups"></a> [subscribed\_log\_groups](#output\_subscribed\_log\_groups) | Existing log groups subscribed by this module, with their filter patterns. Groups created later are enrolled by the controller and are not listed. |
| <a name="output_subscription_dlq_arn"></a> [subscription\_dlq\_arn](#output\_subscription\_dlq\_arn) | ARN of the SQS queue used for EventBridge subscription-controller failures. |
| <a name="output_subscription_filter_name"></a> [subscription\_filter\_name](#output\_subscription\_filter\_name) | Name used for every subscription filter this module and its controller create. Use the same name for filters created elsewhere so a group is not subscribed twice. |
| <a name="output_subscription_role_arn"></a> [subscription\_role\_arn](#output\_subscription\_role\_arn) | ARN of the role CloudWatch Logs uses to write to Firehose, for subscription filters created outside this module. |
<!-- END_TF_DOCS -->
<!-- markdownlint-restore -->
<!-- vale on -->
