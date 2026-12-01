################################################################
# OTLP destination and credentials
################################################################

variable "otlp_endpoint" {
  description = "OTLP collector endpoint, including scheme and port, for example grpcs://otel-grpc-nonprod.monitoring.national.nhs.uk:443."
  type        = string

  validation {
    condition     = can(regex("^(https?|grpcs?)://", var.otlp_endpoint))
    error_message = "otlp_endpoint must start with https://, http://, grpcs:// or grpc://."
  }
}

variable "otlp_protocol" {
  description = "OTLP transport protocol used by the forwarder."
  type        = string
  default     = "grpc"

  validation {
    condition     = contains(["grpc", "http/protobuf"], var.otlp_protocol)
    error_message = "otlp_protocol must be grpc or http/protobuf."
  }
}

variable "otlp_auth_token_secret_arns" {
  description = "Map of token names to Secrets Manager secret ARNs. The forwarder reads the values at runtime (once per cold start), so they never appear in Terraform state or the Lambda environment. The default token name is required."
  type        = map(string)

  validation {
    condition = contains(keys(var.otlp_auth_token_secret_arns), "default") && alltrue([
      for arn in values(var.otlp_auth_token_secret_arns) : can(regex("^arn:[^:]+:secretsmanager:[^:]+:[0-9]{12}:secret:.+$", arn))
    ])
    error_message = "otlp_auth_token_secret_arns must contain a default entry and only Secrets Manager ARNs."
  }
}

variable "secret_kms_key_arns" {
  description = "Customer-managed KMS key ARNs that encrypt the configured secrets. Not needed for the default aws/secretsmanager key."
  type        = list(string)
  default     = []
}

variable "otel_attribute_auth_token_map" {
  description = "Optional map from `resource.attribute=regex` selectors to token names in otlp_auth_token_secret_arns."
  type        = map(string)
  default     = {}
}

variable "otel_resource_attributes" {
  description = "Resource attributes added to every forwarded metric, for example { \"service.namespace\" = \"bcss\", \"deployment.environment\" = \"test\" }."
  type        = map(string)
  default     = {}
}

variable "additional_env_vars" {
  description = "Extra environment variables for the forwarder, for example OTLP_MAX_BATCH_BYTES. Module-managed variables take precedence."
  type        = map(string)
  default     = {}
}

################################################################
# Metric selection and conversion
################################################################

variable "include_filter" {
  description = "CloudWatch metric namespaces and names to stream. Mutually exclusive with exclude_filter. Prefer an include list: streaming every namespace is a common source of unexpected cost."
  type = list(object({
    namespace    = string
    metric_names = optional(list(string), [])
  }))
  default = []
}

variable "exclude_filter" {
  description = "CloudWatch metric namespaces and names to exclude. Mutually exclusive with include_filter."
  type = list(object({
    namespace    = string
    metric_names = optional(list(string), [])
  }))
  default = []
}

variable "statistics_configuration" {
  description = "Optional additional statistics (for example p95) and the metrics they apply to."
  type = list(object({
    additional_statistics = list(string)
    include_metric = list(object({
      metric_name = string
      namespace   = string
    }))
  }))
  default = []
}

variable "metric_stream_output_format" {
  description = "Format written by CloudWatch Metric Streams to Firehose. The forwarder requires opentelemetry1.0."
  type        = string
  default     = "opentelemetry1.0"

  validation {
    condition     = contains(["json", "opentelemetry0.7", "opentelemetry1.0"], var.metric_stream_output_format)
    error_message = "metric_stream_output_format must be json, opentelemetry0.7, or opentelemetry1.0."
  }
}

variable "metric_format" {
  description = "Forwarder output format: prom rewrites names into Prometheus-style series, aws passes CloudWatch names through."
  type        = string
  default     = "prom"

  validation {
    condition     = contains(["prom", "aws"], var.metric_format)
    error_message = "metric_format must be prom or aws."
  }
}

variable "keep_metrics_regex" {
  description = "Optional regular expression; only final metric names matching it are forwarded."
  type        = string
  default     = ""
}

variable "exclude_metrics_regex" {
  description = "Optional regular expression for final metric names to drop."
  type        = string
  default     = ""
}

################################################################
# Runtime and delivery
################################################################

variable "python_version" {
  description = "Python runtime used by the metrics forwarder. Its dependencies are built for this version."
  type        = string
  default     = "python3.12"
}

variable "lambda_architecture" {
  description = "Instruction set architecture of the forwarder."
  type        = string
  default     = "arm64"

  validation {
    condition     = contains(["arm64", "x86_64"], var.lambda_architecture)
    error_message = "lambda_architecture must be arm64 or x86_64."
  }
}

variable "lambda_timeout" {
  description = "Maximum forwarder execution time in seconds. Firehose waits up to five minutes for a synchronous processor."
  type        = number
  default     = 300

  validation {
    condition     = var.lambda_timeout >= 1 && var.lambda_timeout <= 900
    error_message = "lambda_timeout must be between 1 and 900 seconds."
  }
}

variable "lambda_memory_size" {
  description = "Forwarder memory in MB."
  type        = number
  default     = 512
}

variable "lambda_reserved_concurrent_executions" {
  description = "Reserved concurrency for the forwarder, which also caps the load placed on the OTLP endpoint. Use -1 for no reservation."
  type        = number
  default     = 5

  validation {
    condition     = var.lambda_reserved_concurrent_executions >= -1
    error_message = "lambda_reserved_concurrent_executions must be -1 or greater."
  }
}

variable "forwarder_log_retention_days" {
  description = "Retention in days of the forwarder's log group."
  type        = number
  default     = 30
}

variable "forwarder_log_kms_key_arn" {
  description = "Optional customer-managed KMS key ARN for the forwarder's log group. Its policy must allow the CloudWatch Logs service."
  type        = string
  default     = null
}

variable "firehose_lambda_buffer_size_mb" {
  description = "Buffer size in MiB for each forwarder invocation. Lambda accepts 6 MB per synchronous invocation."
  type        = number
  default     = 1
}

variable "firehose_lambda_buffer_interval_seconds" {
  description = "Seconds Firehose buffers records before invoking the forwarder."
  type        = number
  default     = 60
}

variable "firehose_lambda_retries" {
  description = "Times Firehose retries the forwarder for records it marks as failed, before writing them to the failure bucket."
  type        = number
  default     = 3
}

variable "firehose_kms_key_arn" {
  description = "Optional customer-managed KMS key ARN for server-side encryption of the Firehose stream. The metric stream role is granted use of it."
  type        = string
  default     = null
}

variable "failure_bucket_kms_key_arn" {
  description = "Optional customer-managed KMS key ARN for the failure bucket. When null the bucket uses SSE-S3."
  type        = string
  default     = null
}

variable "failure_retention_days" {
  description = "Days before failed records expire from the failure bucket."
  type        = number
  default     = 30

  validation {
    condition     = var.failure_retention_days >= 1
    error_message = "failure_retention_days must be at least 1."
  }
}

variable "s3_prefix" {
  description = "Prefix for records written to the failure bucket."
  type        = string
  default     = "failed-records/"
}
