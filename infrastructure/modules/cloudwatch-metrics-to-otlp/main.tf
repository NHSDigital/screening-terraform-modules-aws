################################################################
# CloudWatch Metrics to OTLP pipeline
#
# Composes screening wrappers for the metric stream, Firehose,
# OTLP forwarder, S3 failure storage, and least-privilege IAM.
################################################################

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

data "aws_iam_policy_document" "firehose_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["firehose.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "metrics_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["streams.metrics.cloudwatch.amazonaws.com"]
    }
  }
}

locals {
  forwarder_function_name = "${substr(module.this.id, 0, 51)}-otel-metrics"
  forwarder_log_group     = "/aws/lambda/${local.forwarder_function_name}"
  delivery_stream_name    = "${substr(module.this.id, 0, 46)}-otel-metrics"
  metric_stream_name      = "${substr(module.this.id, 0, 180)}-metrics"

  forwarder_environment = merge(
    var.additional_env_vars,
    {
      OTLP_ENDPOINT                 = var.otlp_endpoint
      OTLP_PROTOCOL                 = var.otlp_protocol
      OTLP_AUTH_TOKEN_SECRET_ID_MAP = jsonencode(var.otlp_auth_token_secret_arns)
      OTEL_RESOURCE_ATTRIBUTES      = join(",", [for key, value in var.otel_resource_attributes : "${key}=${value}"])
      METRIC_FORMAT                 = var.metric_format
    },
    var.keep_metrics_regex == "" ? {} : { KEEP_METRICS_REGEX = var.keep_metrics_regex },
    var.exclude_metrics_regex == "" ? {} : { EXCLUDE_METRICS_REGEX = var.exclude_metrics_regex },
    length(var.otel_attribute_auth_token_map) == 0 ? {} : { OTEL_ATTRIBUTE_AUTH_TOKEN_MAP = jsonencode(var.otel_attribute_auth_token_map) },
  )

  forwarder_policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [{
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = ["arn:${data.aws_partition.current.partition}:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:${local.forwarder_log_group}:*"]
      }],
      [{
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = distinct(values(var.otlp_auth_token_secret_arns))
      }],
      length(var.secret_kms_key_arns) == 0 ? [] : [{
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = var.secret_kms_key_arns
      }]
    )
  })

  firehose_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:AbortMultipartUpload", "s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"]
        Resource = [module.failure_bucket.bucket_arn]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = ["${module.failure_bucket.bucket_arn}/*"]
      },
      {
        # The unqualified ARN and ":*" together cover the "active" alias that Firehose invokes.
        Effect   = "Allow"
        Action   = ["lambda:InvokeFunction", "lambda:GetFunctionConfiguration"]
        Resource = [module.forwarder.lambda_arn, "${module.forwarder.lambda_arn}:*"]
      }
    ]
  })

  metrics_stream_policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [{
        Effect   = "Allow"
        Action   = ["firehose:PutRecord", "firehose:PutRecordBatch"]
        Resource = ["arn:${data.aws_partition.current.partition}:firehose:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:deliverystream/${local.delivery_stream_name}"]
      }],
      var.firehose_kms_key_arn == null ? [] : [{
        Effect   = "Allow"
        Action   = ["kms:GenerateDataKey", "kms:Decrypt"]
        Resource = [var.firehose_kms_key_arn]
      }]
    )
  })
}

module "failure_bucket" {
  source = "../s3-bucket"

  context            = module.this.context
  name               = "${module.this.name}-otel-metrics-failures"
  kms_master_key_arn = var.failure_bucket_kms_key_arn

  lifecycle_rule = [{
    id     = "expire-failed-records"
    status = "Enabled"
    filter = { prefix = "" }
    expiration = {
      days = var.failure_retention_days
    }
    noncurrent_version_expiration = {
      days = 1
    }
  }]
}

module "iam" {
  source = "../iam"

  context = module.this.context
  name    = "${module.this.name}-otel-metrics-iam"

  roles = {
    firehose = {
      assume_role_policy = data.aws_iam_policy_document.firehose_assume.json
      inline_policies    = { delivery = local.firehose_policy }
    }
    cloudwatch_metrics = {
      assume_role_policy = data.aws_iam_policy_document.metrics_assume.json
      inline_policies    = { delivery = local.metrics_stream_policy }
    }
  }
}

module "forwarder" {
  source = "../lambda"

  context                        = module.this.context
  name                           = "${module.this.name}-otel-metrics-forwarder"
  function_name                  = local.forwarder_function_name
  handler_prefix                 = "function"
  function_description           = "Forward CloudWatch Metrics from Firehose to the configured OTLP endpoint"
  python_version                 = var.python_version
  source_path                    = "${path.module}/../../lambdas/otel_cw_metrics_python"
  bundle_files                   = ["function.py"]
  architectures                  = [var.lambda_architecture]
  timeout                        = var.lambda_timeout
  memory_size                    = var.lambda_memory_size
  reserved_concurrent_executions = var.lambda_reserved_concurrent_executions
  publish                        = true
  attach_default_policies        = false
  attach_cloudwatch_logs_policy  = false
  execution_policy_json          = local.forwarder_policy
  environment_variables          = local.forwarder_environment

  # The Lambda wrapper creates the log group itself; a second resource with the same name would clash.
  cloudwatch_logs_retention_in_days = var.forwarder_log_retention_days
  cloudwatch_logs_kms_key_id        = var.forwarder_log_kms_key_arn
}

# Firehose invokes the alias, so a new version only takes effect once the alias moves to it.
resource "aws_lambda_alias" "active" {
  count = module.this.enabled ? 1 : 0

  name             = "active"
  function_name    = module.forwarder.function_name
  function_version = module.forwarder.lambda_function_version
}

module "firehose" {
  source = "../firehose-extended-s3"

  context                        = module.this.context
  name                           = "${module.this.name}-otel-metrics-firehose"
  delivery_stream_name           = local.delivery_stream_name
  bucket_arn                     = module.failure_bucket.bucket_arn
  role_arn                       = module.iam.role_arns["firehose"]
  lambda_arn                     = try(aws_lambda_alias.active[0].arn, module.forwarder.lambda_arn)
  prefix                         = var.s3_prefix
  kms_key_arn                    = var.firehose_kms_key_arn
  lambda_buffer_size_mb          = var.firehose_lambda_buffer_size_mb
  lambda_buffer_interval_seconds = var.firehose_lambda_buffer_interval_seconds
  lambda_retries                 = var.firehose_lambda_retries
}

module "metric_stream" {
  source = "../cloudwatch-metric-stream"

  context     = module.this.context
  name        = "${module.this.name}-otel-metrics-stream"
  stream_name = local.metric_stream_name

  firehose_arn             = module.firehose.delivery_stream_arn
  role_arn                 = module.iam.role_arns["cloudwatch_metrics"]
  output_format            = var.metric_stream_output_format
  include_filter           = var.include_filter
  exclude_filter           = var.exclude_filter
  statistics_configuration = var.statistics_configuration
}
