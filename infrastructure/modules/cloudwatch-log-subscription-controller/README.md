# CloudWatch Log Subscription Controller

Subscribes future CloudWatch log groups whose names match configured prefixes. An EventBridge rule receives CloudTrail `CreateLogGroup` events and invokes a screening-owned Lambda controller. Use `cloudwatch-log-subscription-filter` for log groups already present at deployment.

## What this module enforces

| Control | How it is enforced |
| --- | --- |
| Prefix scoping | Controller only subscribes groups matching configured prefixes |
| Idempotency | Matching existing filters are left unchanged; conflicting names fail visibly |
| Least privilege | Controller role is scoped to matching group ARN patterns and the supplied delivery role |
| Retry and recovery | EventBridge retries delivery and sends exhausted events to the supplied SQS DLQ |
| Logging | Controller logs use the screening CloudWatch Logs wrapper |

## Usage

### Subscribe future groups

```hcl
module "future_log_groups" {
  source = "../../modules/cloudwatch-log-subscription-controller"

  context = module.this.context
  name    = "otel-log-enrolment"

  log_group_prefixes = ["/aws/lambda/my-service-"]
  destination_arn       = module.firehose.delivery_stream_arn
  subscription_role_arn = module.iam.role_arns["cloudwatch_logs"]
  dead_letter_queue_arn = module.subscription_dlq.queue_arn
}
```

The queue must allow EventBridge to send failed invocations. The screening SQS wrapper can provide that policy:

```hcl
data "aws_caller_identity" "current" {}

module "subscription_dlq" {
  source = "../../modules/sqs"

  context = module.this.context
  name    = "otel-subscription-dlq"

  publisher_statements = {
    eventbridge = {
      principals = {
        type        = "Service"
        identifiers = ["events.amazonaws.com"]
      }
      source_accounts = [data.aws_caller_identity.current.account_id]
    }
  }
}
```

### Use an event filter pattern

```hcl
module "error_log_groups" {
  source = "../../modules/cloudwatch-log-subscription-controller"

  context = module.this.context
  name    = "otel-error-enrolment"

  log_group_prefixes = ["/aws/lambda/api-"]
  destination_arn       = module.firehose.delivery_stream_arn
  subscription_role_arn = module.iam.role_arns["cloudwatch_logs"]
  dead_letter_queue_arn = module.subscription_dlq.queue_arn
  filter_pattern       = "ERROR"
}
```

### Use a customer-managed log key

```hcl
module "future_log_groups" {
  source = "../../modules/cloudwatch-log-subscription-controller"

  context = module.this.context
  name    = "otel-log-enrolment"

  log_group_prefixes = ["/aws/lambda/my-service-"]
  destination_arn       = module.firehose.delivery_stream_arn
  subscription_role_arn = module.iam.role_arns["cloudwatch_logs"]
  dead_letter_queue_arn = module.subscription_dlq.queue_arn
  kms_key_id = module.logs_kms.key_arn
}
```

## Operational constraints

- The EventBridge rule is regional and handles log groups created after deployment. Existing groups must be subscribed separately.
- Subscription is asynchronous; there may be a short interval after group creation before the filter is attached.
- The SQS queue policy must allow EventBridge to deliver dead-letter messages.
- A same-name subscription filter with different settings is treated as a conflict and routed through EventBridge retries to the DLQ rather than overwritten.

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
| <a name="module_controller"></a> [controller](#module\_controller) | ../lambda | n/a |
| <a name="module_eventbridge"></a> [eventbridge](#module\_eventbridge) | ../eventbridge | n/a |
| <a name="module_this"></a> [this](#module\_this) | ../tags | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_lambda_permission.eventbridge](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_permission) | resource |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_additional_tag_map"></a> [additional\_tag\_map](#input\_additional\_tag\_map) | Additional key-value pairs to add to each map in `tags_as_list_of_maps`. Not added to `tags` or `id`.<br/>This is for some rare cases where resources want additional configuration of tags<br/>and therefore take a list of maps with tag key, value, and additional configuration. | `map(string)` | `{}` | no |
| <a name="input_application_role"></a> [application\_role](#input\_application\_role) | The role the application is performing | `string` | `"General"` | no |
| <a name="input_attributes"></a> [attributes](#input\_attributes) | ID element. Additional attributes (e.g. `workers` or `cluster`) to add to `id`,<br/>in the order they appear in the list. New attributes are appended to the<br/>end of the list. The elements of the list are joined by the `delimiter`<br/>and treated as a single ID element. | `list(string)` | `[]` | no |
| <a name="input_aws_region"></a> [aws\_region](#input\_aws\_region) | The AWS region | `string` | `"eu-west-2"` | no |
| <a name="input_context"></a> [context](#input\_context) | Single object for setting entire context at once.<br/>See description of individual variables for details.<br/>Leave string and numeric variables as `null` to use default value.<br/>Individual variable settings (non-null) override settings in context object,<br/>except for attributes, tags, and additional\_tag\_map, which are merged. | `any` | <pre>{<br/>  "additional_tag_map": {},<br/>  "attributes": [],<br/>  "delimiter": null,<br/>  "descriptor_formats": {},<br/>  "enabled": true,<br/>  "environment": null,<br/>  "id_length_limit": null,<br/>  "label_key_case": null,<br/>  "label_order": [],<br/>  "label_value_case": null,<br/>  "labels_as_tags": [<br/>    "unset"<br/>  ],<br/>  "name": null,<br/>  "project": null,<br/>  "regex_replace_chars": null,<br/>  "region": null,<br/>  "service": null,<br/>  "stack": null,<br/>  "tags": {},<br/>  "terraform_source": null,<br/>  "workspace": null<br/>}</pre> | no |
| <a name="input_data_classification"></a> [data\_classification](#input\_data\_classification) | Used to identify the data classification of the resource, e.g 1-5 | `string` | `"n/a"` | no |
| <a name="input_data_type"></a> [data\_type](#input\_data\_type) | The tag data\_type | `string` | `"None"` | no |
| <a name="input_dead_letter_queue_arn"></a> [dead\_letter\_queue\_arn](#input\_dead\_letter\_queue\_arn) | ARN of an SQS queue used as the EventBridge target dead-letter queue. | `string` | n/a | yes |
| <a name="input_delimiter"></a> [delimiter](#input\_delimiter) | Delimiter to be used between ID elements.<br/>Defaults to `-` (hyphen). Set to `""` to use no delimiter at all. | `string` | `null` | no |
| <a name="input_descriptor_formats"></a> [descriptor\_formats](#input\_descriptor\_formats) | Describe additional descriptors to be output in the `descriptors` output map.<br/>Map of maps. Keys are names of descriptors. Values are maps of the form<br/>`{<br/>    format = string<br/>    labels = list(string)<br/>}`<br/>(Type is `any` so the map values can later be enhanced to provide additional options.)<br/>`format` is a Terraform format string to be passed to the `format()` function.<br/>`labels` is a list of labels, in order, to pass to `format()` function.<br/>Label values will be normalized before being passed to `format()` so they will be<br/>identical to how they appear in `id`.<br/>Default is `{}` (`descriptors` output will be empty). | `any` | `{}` | no |
| <a name="input_destination_arn"></a> [destination\_arn](#input\_destination\_arn) | ARN of the same-account Firehose delivery stream. | `string` | n/a | yes |
| <a name="input_enabled"></a> [enabled](#input\_enabled) | Set to false to prevent the module from creating any resources | `bool` | `null` | no |
| <a name="input_environment"></a> [environment](#input\_environment) | ID element. Usually used to indicate role, e.g. 'prd', 'dev', 'test', 'preprod', 'prod', 'uat' | `string` | `null` | no |
| <a name="input_exclude_log_group_names"></a> [exclude\_log\_group\_names](#input\_exclude\_log\_group\_names) | Exact log group names that are never subscribed, for example the forwarder's own log group. The controller's own log group is always excluded. | `list(string)` | `[]` | no |
| <a name="input_filter_name"></a> [filter\_name](#input\_filter\_name) | Optional subscription filter name. When null, module.this.id is used. Set it to the name used by the module that subscribes existing groups, so a group is never subscribed twice. | `string` | `null` | no |
| <a name="input_filter_pattern"></a> [filter\_pattern](#input\_filter\_pattern) | CloudWatch Logs filter pattern for matching newly created groups. | `string` | `""` | no |
| <a name="input_id_length_limit"></a> [id\_length\_limit](#input\_id\_length\_limit) | Limit `id` to this many characters (minimum 6).<br/>Set to `0` for unlimited length.<br/>Set to `null` for keep the existing setting, which defaults to `0`.<br/>Does not affect `id_full`. | `number` | `null` | no |
| <a name="input_kms_key_id"></a> [kms\_key\_id](#input\_kms\_key\_id) | Optional KMS key ARN for the controller Lambda log group. | `string` | `null` | no |
| <a name="input_label_key_case"></a> [label\_key\_case](#input\_label\_key\_case) | Controls the letter case of the `tags` keys (label names) for tags generated by this module.<br/>Does not affect keys of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper`.<br/>Default value: `title`. | `string` | `null` | no |
| <a name="input_label_order"></a> [label\_order](#input\_label\_order) | The order in which the labels (ID elements) appear in the `id`.<br/>Defaults to ["namespace", "environment", "stage", "name", "attributes"].<br/>You can omit any of the 6 labels ("tenant" is the 6th), but at least one must be present. | `list(string)` | `null` | no |
| <a name="input_label_value_case"></a> [label\_value\_case](#input\_label\_value\_case) | Controls the letter case of ID elements (labels) as included in `id`,<br/>set as tag values, and output by this module individually.<br/>Does not affect values of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper` and `none` (no transformation).<br/>Set this to `title` and set `delimiter` to `""` to yield Pascal Case IDs.<br/>Default value: `lower`. | `string` | `null` | no |
| <a name="input_labels_as_tags"></a> [labels\_as\_tags](#input\_labels\_as\_tags) | Set of labels (ID elements) to include as tags in the `tags` output.<br/>Default is to include all labels.<br/>Tags with empty values will not be included in the `tags` output.<br/>Set to `[]` to suppress all generated tags.<br/>**Notes:**<br/>  The value of the `name` tag, if included, will be the `id`, not the `name`.<br/>  Unlike other `null-label` inputs, the initial setting of `labels_as_tags` cannot be<br/>  changed in later chained modules. Attempts to change it will be silently ignored. | `set(string)` | <pre>[<br/>  "default"<br/>]</pre> | no |
| <a name="input_log_group_prefixes"></a> [log\_group\_prefixes](#input\_log\_group\_prefixes) | Non-empty list of log-group name prefixes to subscribe as groups are created. | `list(string)` | n/a | yes |
| <a name="input_log_retention_days"></a> [log\_retention\_days](#input\_log\_retention\_days) | Retention period for the controller Lambda log group. | `number` | `30` | no |
| <a name="input_name"></a> [name](#input\_name) | ID element. Usually the component or solution name, e.g. 'app' or 'jenkins'.<br/>This is the only ID element not also included as a `tag`.<br/>The "name" tag is set to the full `id` string. There is no tag with the value of the `name` input. | `string` | `null` | no |
| <a name="input_on_off_pattern"></a> [on\_off\_pattern](#input\_on\_off\_pattern) | Used to turn resources on and off based on a time pattern | `string` | `"n/a"` | no |
| <a name="input_owner"></a> [owner](#input\_owner) | The name and or NHS.net email address of the service owner | `string` | `"None"` | no |
| <a name="input_prefix_exclude_regexes"></a> [prefix\_exclude\_regexes](#input\_prefix\_exclude\_regexes) | Optional map of log-group prefixes to regular expressions that exclude matching group names. | `map(list(string))` | `{}` | no |
| <a name="input_prefix_filter_patterns"></a> [prefix\_filter\_patterns](#input\_prefix\_filter\_patterns) | Optional map of log-group prefixes to CloudWatch Logs filter patterns. The longest matching prefix takes precedence. | `map(string)` | `{}` | no |
| <a name="input_project"></a> [project](#input\_project) | ID element. A project identifier, indicating the name or role of the project the resource is for, such as `website` or `api` | `string` | `null` | no |
| <a name="input_public_facing"></a> [public\_facing](#input\_public\_facing) | Whether this resource is public facing | `bool` | `false` | no |
| <a name="input_python_version"></a> [python\_version](#input\_python\_version) | Python runtime used by the subscription controller Lambda. | `string` | `"python3.12"` | no |
| <a name="input_regex_replace_chars"></a> [regex\_replace\_chars](#input\_regex\_replace\_chars) | Terraform regular expression (regex) string.<br/>Characters matching the regex will be removed from the ID elements.<br/>If not set, `"/[^a-zA-Z0-9-]/"` is used to remove all characters other than hyphens, letters and digits. | `string` | `null` | no |
| <a name="input_region"></a> [region](#input\_region) | ID element \_(Rarely used, not included by default)\_.  Usually an abbreviation of the selected AWS region e.g. 'uw2', 'ew2' or 'gbl' for resources like IAM roles that have no region | `string` | `null` | no |
| <a name="input_service"></a> [service](#input\_service) | ID element. Usually an abbreviation of your service directorate name, e.g. 'bcss' or 'csms', to help ensure generated IDs are globally unique | `string` | `null` | no |
| <a name="input_service_category"></a> [service\_category](#input\_service\_category) | The tag service\_category | `string` | `"n/a"` | no |
| <a name="input_stack"></a> [stack](#input\_stack) | ID element. The name of the stack/component, e.g. `database`, `web`, `waf`, `eks` | `string` | `null` | no |
| <a name="input_subscription_role_arn"></a> [subscription\_role\_arn](#input\_subscription\_role\_arn) | IAM role ARN that allows CloudWatch Logs to write to the Firehose stream. | `string` | n/a | yes |
| <a name="input_tag_version"></a> [tag\_version](#input\_tag\_version) | Used to identify the tagging version in use | `string` | `"1.0"` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Additional tags (e.g. `{'BusinessUnit': 'XYZ'}`).<br/>Neither the tag keys nor the tag values will be modified by this module. | `map(string)` | `{}` | no |
| <a name="input_terraform_source"></a> [terraform\_source](#input\_terraform\_source) | Source location to record in the Terraform\_source tag. Defaults to the caller module path when not set. | `string` | `null` | no |
| <a name="input_tool"></a> [tool](#input\_tool) | The tool used to deploy the resource | `string` | `"Terraform"` | no |
| <a name="input_workspace"></a> [workspace](#input\_workspace) | ID element. The Terraform workspace, to help ensure generated IDs are unique across workspaces | `string` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_controller_function_arn"></a> [controller\_function\_arn](#output\_controller\_function\_arn) | ARN of the Lambda function that enrols future matching log groups. |
| <a name="output_controller_log_group_name"></a> [controller\_log\_group\_name](#output\_controller\_log\_group\_name) | Name of the controller Lambda's log group. |
| <a name="output_event_rule_arn"></a> [event\_rule\_arn](#output\_event\_rule\_arn) | ARN of the EventBridge rule that receives CreateLogGroup API events. |
<!-- END_TF_DOCS -->
<!-- markdownlint-restore -->
<!-- vale on -->
