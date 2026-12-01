# Firehose Extended S3

First-party Firehose delivery-stream primitive for pipelines that transform records with Lambda and retain failures in an encrypted S3 bucket. IAM roles, Lambda functions, buckets, and CloudWatch log groups are supplied by the caller.

## What this module enforces

| Control | How it is enforced |
| --- | --- |
| S3 destination | Requires an existing bucket ARN; bucket encryption and access policy remain with the S3 wrapper |
| Processing | Lambda transformation is enabled for every stream |
| Permissions | Requires a caller-supplied scoped delivery role |
| Failure handling | Configurable S3 error prefix and Lambda retry count |
| Creation gate and tagging | Context-derived creation gate and tags |

## Usage

### Minimal

```hcl
module "firehose" {
  source = "../../modules/firehose-extended-s3"

  context = module.this.context
  name    = "otel-logs"

  bucket_arn = module.failure_bucket.bucket_arn
  role_arn   = module.iam.role_arns["firehose"]
  lambda_arn = module.forwarder.lambda_arn
}
```

Set `delivery_stream_name` when another IAM policy must refer to the stream ARN without depending on its creation.

### Tune buffering and retained-data prefix

```hcl
module "firehose" {
  source = "../../modules/firehose-extended-s3"

  context = module.this.context
  name    = "otel-metrics"

  bucket_arn                  = module.failure_bucket.bucket_arn
  role_arn                    = module.iam.role_arns["firehose"]
  lambda_arn                  = module.forwarder.lambda_arn
  delivery_stream_name        = "bcss-prod-otel-metrics"
  prefix                      = "metrics/"
  error_output_prefix         = "errors/!{firehose:error-output-type}/"
  buffering_size_mb           = 10
  buffering_interval_seconds  = 120
}
```

### Enable Firehose delivery logging

```hcl
module "firehose" {
  source = "../../modules/firehose-extended-s3"

  context = module.this.context
  name    = "otel-logs"

  bucket_arn = module.failure_bucket.bucket_arn
  role_arn   = module.iam.role_arns["firehose"]
  lambda_arn = module.forwarder.lambda_arn
  logging = {
    log_group_name  = module.firehose_logs.log_group_name
    log_stream_name = "delivery"
  }
}
```

The caller must grant Firehose permission to write to the bucket, invoke the transform Lambda, and write to the configured log stream. Successful transform records should be returned as `Dropped`; failures should be returned as `ProcessingFailed` so Firehose can preserve them in S3.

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
| <a name="module_this"></a> [this](#module\_this) | ../tags | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_kinesis_firehose_delivery_stream.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/kinesis_firehose_delivery_stream) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_additional_tag_map"></a> [additional\_tag\_map](#input\_additional\_tag\_map) | Additional key-value pairs to add to each map in `tags_as_list_of_maps`. Not added to `tags` or `id`.<br/>This is for some rare cases where resources want additional configuration of tags<br/>and therefore take a list of maps with tag key, value, and additional configuration. | `map(string)` | `{}` | no |
| <a name="input_application_role"></a> [application\_role](#input\_application\_role) | The role the application is performing | `string` | `"General"` | no |
| <a name="input_attributes"></a> [attributes](#input\_attributes) | ID element. Additional attributes (e.g. `workers` or `cluster`) to add to `id`,<br/>in the order they appear in the list. New attributes are appended to the<br/>end of the list. The elements of the list are joined by the `delimiter`<br/>and treated as a single ID element. | `list(string)` | `[]` | no |
| <a name="input_aws_region"></a> [aws\_region](#input\_aws\_region) | The AWS region | `string` | `"eu-west-2"` | no |
| <a name="input_bucket_arn"></a> [bucket\_arn](#input\_bucket\_arn) | ARN of the pre-created private S3 bucket used for Firehose backup and failed records. | `string` | n/a | yes |
| <a name="input_buffering_interval_seconds"></a> [buffering\_interval\_seconds](#input\_buffering\_interval\_seconds) | Firehose S3 destination buffering interval in seconds. | `number` | `300` | no |
| <a name="input_buffering_size_mb"></a> [buffering\_size\_mb](#input\_buffering\_size\_mb) | Firehose S3 destination buffer size in MiB. | `number` | `5` | no |
| <a name="input_compression_format"></a> [compression\_format](#input\_compression\_format) | Compression applied to S3 objects written by Firehose. | `string` | `"GZIP"` | no |
| <a name="input_context"></a> [context](#input\_context) | Single object for setting entire context at once.<br/>See description of individual variables for details.<br/>Leave string and numeric variables as `null` to use default value.<br/>Individual variable settings (non-null) override settings in context object,<br/>except for attributes, tags, and additional\_tag\_map, which are merged. | `any` | <pre>{<br/>  "additional_tag_map": {},<br/>  "attributes": [],<br/>  "delimiter": null,<br/>  "descriptor_formats": {},<br/>  "enabled": true,<br/>  "environment": null,<br/>  "id_length_limit": null,<br/>  "label_key_case": null,<br/>  "label_order": [],<br/>  "label_value_case": null,<br/>  "labels_as_tags": [<br/>    "unset"<br/>  ],<br/>  "name": null,<br/>  "project": null,<br/>  "regex_replace_chars": null,<br/>  "region": null,<br/>  "service": null,<br/>  "stack": null,<br/>  "tags": {},<br/>  "terraform_source": null,<br/>  "workspace": null<br/>}</pre> | no |
| <a name="input_data_classification"></a> [data\_classification](#input\_data\_classification) | Used to identify the data classification of the resource, e.g 1-5 | `string` | `"n/a"` | no |
| <a name="input_data_type"></a> [data\_type](#input\_data\_type) | The tag data\_type | `string` | `"None"` | no |
| <a name="input_delimiter"></a> [delimiter](#input\_delimiter) | Delimiter to be used between ID elements.<br/>Defaults to `-` (hyphen). Set to `""` to use no delimiter at all. | `string` | `null` | no |
| <a name="input_delivery_stream_name"></a> [delivery\_stream\_name](#input\_delivery\_stream\_name) | Optional explicit delivery stream name. When null, the name is derived from module.this.id. | `string` | `null` | no |
| <a name="input_descriptor_formats"></a> [descriptor\_formats](#input\_descriptor\_formats) | Describe additional descriptors to be output in the `descriptors` output map.<br/>Map of maps. Keys are names of descriptors. Values are maps of the form<br/>`{<br/>    format = string<br/>    labels = list(string)<br/>}`<br/>(Type is `any` so the map values can later be enhanced to provide additional options.)<br/>`format` is a Terraform format string to be passed to the `format()` function.<br/>`labels` is a list of labels, in order, to pass to `format()` function.<br/>Label values will be normalized before being passed to `format()` so they will be<br/>identical to how they appear in `id`.<br/>Default is `{}` (`descriptors` output will be empty). | `any` | `{}` | no |
| <a name="input_enabled"></a> [enabled](#input\_enabled) | Set to false to prevent the module from creating any resources | `bool` | `null` | no |
| <a name="input_environment"></a> [environment](#input\_environment) | ID element. Usually used to indicate role, e.g. 'prd', 'dev', 'test', 'preprod', 'prod', 'uat' | `string` | `null` | no |
| <a name="input_error_output_prefix"></a> [error\_output\_prefix](#input\_error\_output\_prefix) | S3 prefix for Firehose delivery errors. | `string` | `"errors/!{firehose:error-output-type}/"` | no |
| <a name="input_id_length_limit"></a> [id\_length\_limit](#input\_id\_length\_limit) | Limit `id` to this many characters (minimum 6).<br/>Set to `0` for unlimited length.<br/>Set to `null` for keep the existing setting, which defaults to `0`.<br/>Does not affect `id_full`. | `number` | `null` | no |
| <a name="input_kms_key_arn"></a> [kms\_key\_arn](#input\_kms\_key\_arn) | Optional customer-managed KMS key ARN for server-side encryption of data held in the stream. Callers that write to the stream (for example the CloudWatch Logs subscription role) then also need kms:GenerateDataKey and kms:Decrypt on the key. | `string` | `null` | no |
| <a name="input_label_key_case"></a> [label\_key\_case](#input\_label\_key\_case) | Controls the letter case of the `tags` keys (label names) for tags generated by this module.<br/>Does not affect keys of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper`.<br/>Default value: `title`. | `string` | `null` | no |
| <a name="input_label_order"></a> [label\_order](#input\_label\_order) | The order in which the labels (ID elements) appear in the `id`.<br/>Defaults to ["namespace", "environment", "stage", "name", "attributes"].<br/>You can omit any of the 6 labels ("tenant" is the 6th), but at least one must be present. | `list(string)` | `null` | no |
| <a name="input_label_value_case"></a> [label\_value\_case](#input\_label\_value\_case) | Controls the letter case of ID elements (labels) as included in `id`,<br/>set as tag values, and output by this module individually.<br/>Does not affect values of tags passed in via the `tags` input.<br/>Possible values: `lower`, `title`, `upper` and `none` (no transformation).<br/>Set this to `title` and set `delimiter` to `""` to yield Pascal Case IDs.<br/>Default value: `lower`. | `string` | `null` | no |
| <a name="input_labels_as_tags"></a> [labels\_as\_tags](#input\_labels\_as\_tags) | Set of labels (ID elements) to include as tags in the `tags` output.<br/>Default is to include all labels.<br/>Tags with empty values will not be included in the `tags` output.<br/>Set to `[]` to suppress all generated tags.<br/>**Notes:**<br/>  The value of the `name` tag, if included, will be the `id`, not the `name`.<br/>  Unlike other `null-label` inputs, the initial setting of `labels_as_tags` cannot be<br/>  changed in later chained modules. Attempts to change it will be silently ignored. | `set(string)` | <pre>[<br/>  "default"<br/>]</pre> | no |
| <a name="input_lambda_arn"></a> [lambda\_arn](#input\_lambda\_arn) | ARN of the pre-created Lambda function used to transform Firehose records. | `string` | n/a | yes |
| <a name="input_lambda_buffer_interval_seconds"></a> [lambda\_buffer\_interval\_seconds](#input\_lambda\_buffer\_interval\_seconds) | Buffer interval for each Lambda transform invocation in seconds. | `number` | `60` | no |
| <a name="input_lambda_buffer_size_mb"></a> [lambda\_buffer\_size\_mb](#input\_lambda\_buffer\_size\_mb) | Buffer size for each Lambda transform invocation in MiB. Smaller buffers leave headroom under Lambda's 6 MB invocation payload limit when records expand after processing. The Firehose service default is 1. | `number` | `1` | no |
| <a name="input_lambda_retries"></a> [lambda\_retries](#input\_lambda\_retries) | Number of Firehose retries when the Lambda transform reports failure. | `number` | `3` | no |
| <a name="input_logging"></a> [logging](#input\_logging) | Optional CloudWatch log group and stream for Firehose delivery logs. | <pre>object({<br/>    enabled         = optional(bool, true)<br/>    log_group_name  = string<br/>    log_stream_name = string<br/>  })</pre> | `null` | no |
| <a name="input_name"></a> [name](#input\_name) | ID element. Usually the component or solution name, e.g. 'app' or 'jenkins'.<br/>This is the only ID element not also included as a `tag`.<br/>The "name" tag is set to the full `id` string. There is no tag with the value of the `name` input. | `string` | `null` | no |
| <a name="input_on_off_pattern"></a> [on\_off\_pattern](#input\_on\_off\_pattern) | Used to turn resources on and off based on a time pattern | `string` | `"n/a"` | no |
| <a name="input_owner"></a> [owner](#input\_owner) | The name and or NHS.net email address of the service owner | `string` | `"None"` | no |
| <a name="input_prefix"></a> [prefix](#input\_prefix) | S3 prefix for delivered records. The OTLP forwarders mark successful records Dropped, so this is primarily for retained data. | `string` | `"failed-records/"` | no |
| <a name="input_project"></a> [project](#input\_project) | ID element. A project identifier, indicating the name or role of the project the resource is for, such as `website` or `api` | `string` | `null` | no |
| <a name="input_public_facing"></a> [public\_facing](#input\_public\_facing) | Whether this resource is public facing | `bool` | `false` | no |
| <a name="input_regex_replace_chars"></a> [regex\_replace\_chars](#input\_regex\_replace\_chars) | Terraform regular expression (regex) string.<br/>Characters matching the regex will be removed from the ID elements.<br/>If not set, `"/[^a-zA-Z0-9-]/"` is used to remove all characters other than hyphens, letters and digits. | `string` | `null` | no |
| <a name="input_region"></a> [region](#input\_region) | ID element \_(Rarely used, not included by default)\_.  Usually an abbreviation of the selected AWS region e.g. 'uw2', 'ew2' or 'gbl' for resources like IAM roles that have no region | `string` | `null` | no |
| <a name="input_role_arn"></a> [role\_arn](#input\_role\_arn) | ARN of the pre-created Firehose delivery role with least-privilege S3, Lambda, and logging permissions. | `string` | n/a | yes |
| <a name="input_service"></a> [service](#input\_service) | ID element. Usually an abbreviation of your service directorate name, e.g. 'bcss' or 'csms', to help ensure generated IDs are globally unique | `string` | `null` | no |
| <a name="input_service_category"></a> [service\_category](#input\_service\_category) | The tag service\_category | `string` | `"n/a"` | no |
| <a name="input_stack"></a> [stack](#input\_stack) | ID element. The name of the stack/component, e.g. `database`, `web`, `waf`, `eks` | `string` | `null` | no |
| <a name="input_tag_version"></a> [tag\_version](#input\_tag\_version) | Used to identify the tagging version in use | `string` | `"1.0"` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Additional tags (e.g. `{'BusinessUnit': 'XYZ'}`).<br/>Neither the tag keys nor the tag values will be modified by this module. | `map(string)` | `{}` | no |
| <a name="input_terraform_source"></a> [terraform\_source](#input\_terraform\_source) | Source location to record in the Terraform\_source tag. Defaults to the caller module path when not set. | `string` | `null` | no |
| <a name="input_tool"></a> [tool](#input\_tool) | The tool used to deploy the resource | `string` | `"Terraform"` | no |
| <a name="input_workspace"></a> [workspace](#input\_workspace) | ID element. The Terraform workspace, to help ensure generated IDs are unique across workspaces | `string` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_delivery_stream_arn"></a> [delivery\_stream\_arn](#output\_delivery\_stream\_arn) | ARN of the Firehose delivery stream. |
| <a name="output_delivery_stream_name"></a> [delivery\_stream\_name](#output\_delivery\_stream\_name) | Name of the Firehose delivery stream. |
<!-- END_TF_DOCS -->
<!-- markdownlint-restore -->
<!-- vale on -->
