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

variable "log_group_auth_token_map" {
  description = "Optional map from log-group regular expressions to token names in otlp_auth_token_secret_arns."
  type        = map(string)
  default     = {}
}

variable "otel_attribute_auth_token_map" {
  description = "Optional map from `resource.attribute=regex` selectors to token names in otlp_auth_token_secret_arns. Applied after log-group selection, so it can override it."
  type        = map(string)
  default     = {}
}

################################################################
# Telemetry attributes and processing
################################################################

variable "otel_resource_attributes" {
  description = "Resource attributes added to every forwarded log record, for example { \"service.namespace\" = \"bcss\", \"deployment.environment\" = \"test\" }. These take precedence over attributes extracted from log group names."
  type        = map(string)
  default     = {}
}

variable "log_group_regexes" {
  description = "Ordered regular expressions with named groups applied to the log group name; the first match wins. Use a double underscore for a dot, so (?P<service__name>...) sets service.name."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for pattern in var.log_group_regexes : can(regexall(pattern, ""))])
    error_message = "Every entry in log_group_regexes must be a valid regular expression."
  }
}

variable "log_group_resource_attributes" {
  description = "Map from log-group regular expressions to `key=value,key=value` resource attributes, for example { \"^/aws/lambda/\" = \"cloud.platform=aws_lambda\" }."
  type        = map(string)
  default     = {}
}

variable "log_line_regex" {
  description = "Regular expression with named groups that extracts record attributes from each log message. Either a single pattern or a JSON array of { regex, log_group } objects."
  type        = string
  default     = ""
}

variable "log_line_json_paths" {
  description = "Extracts record attributes from JSON log lines, as `attr=path,attr=path` or a JSON array of { attr, path, log_group } objects, for example severity.text=level."
  type        = string
  default     = ""
}

variable "log_redaction_config" {
  description = <<-EOT
    Rules that redact, hash or remove sensitive values from each log message before it leaves the account,
    as a list of rule objects or a JSON string. Each rule has a `regex` (raw text) or `path` (JSONPath into a
    JSON log line), an `action` (redact, hash, or remove for path rules) and an optional `log_group` regular
    expression. Invalid configuration stops the forwarder rather than forwarding unredacted logs. See
    lambdas/otel_cw_logs_python/README.md. Lambda environments are limited to 4 KB, so use
    log_redaction_config_file with a layer for larger configurations.
  EOT
  type        = any
  default     = null
}

variable "log_redaction_config_file" {
  description = "Path of a redaction rules JSON file inside the Lambda, for example /opt/redaction.json from a layer. Mutually exclusive with log_redaction_config."
  type        = string
  default     = null
}

variable "hash_salt" {
  description = "Default salt for `hash` redaction rules that do not set their own. Visible to anyone who can read the Lambda configuration, so treat hashing of low-entropy identifiers such as NHS numbers as pseudonymisation, not anonymisation."
  type        = string
  default     = null
  sensitive   = true
}

variable "lambda_layers" {
  description = "Lambda layer ARNs to attach to the forwarder, for example a layer carrying the redaction rules file."
  type        = list(string)
  default     = []
}

variable "otlp_log_batch_details" {
  description = "Temporarily log which log groups are in each OTLP request, to check batching. Message bodies and tokens are never logged. When null the forwarder default (false) applies."
  type        = bool
  default     = null
}

variable "rate_limit" {
  description = "Maximum OTLP pushes per second. When null, pushes are not rate limited."
  type        = number
  default     = null

  validation {
    condition     = var.rate_limit == null || var.rate_limit >= 0
    error_message = "rate_limit must be null or zero or greater."
  }
}

variable "additional_env_vars" {
  description = "Extra environment variables for the forwarder, for example OTLP_MAX_BATCH_BYTES. Module-managed variables take precedence."
  type        = map(string)
  default     = {}
}

################################################################
# Log selection and subscription
################################################################

variable "log_group_prefixes" {
  description = "Non-empty list of log-group prefixes to subscribe, both for discovered existing groups and future groups."
  type        = list(string)

  validation {
    condition     = length(var.log_group_prefixes) > 0 && alltrue([for prefix in var.log_group_prefixes : length(trimspace(prefix)) > 0])
    error_message = "log_group_prefixes must contain at least one non-empty prefix."
  }
}

variable "prefix_filter_patterns" {
  description = "Optional CloudWatch Logs filter patterns keyed by prefix; the longest matching prefix wins. For example, a prefix for VPC flow logs can use a pattern that forwards only REJECT records."
  type        = map(string)
  default     = {}
}

variable "prefix_exclude_regexes" {
  description = "Optional regular expressions keyed by prefix to exclude matching log-group names."
  type        = map(list(string))
  default     = {}

  validation {
    condition = alltrue(flatten([
      for patterns in values(var.prefix_exclude_regexes) : [
        for pattern in patterns : can(regexall(pattern, ""))
      ]
    ]))
    error_message = "Each prefix exclusion must be a valid regular expression."
  }
}

variable "exclude_log_group_names" {
  description = "Exact log group names that are never subscribed. The forwarder's and enrolment controller's own log groups are always excluded, because forwarding them would create a feedback loop."
  type        = list(string)
  default     = []
}

variable "filter_pattern" {
  description = "Default CloudWatch Logs filter pattern for prefixes without an explicit pattern."
  type        = string
  default     = ""
}

variable "subscribe_future_log_groups" {
  description = "Whether to enrol future matching log groups through an EventBridge rule on CreateLogGroup events."
  type        = bool
  default     = true
}

################################################################
# Runtime and delivery
################################################################

variable "python_version" {
  description = "Python runtime used by the forwarder and subscription controller. The forwarder's dependencies are built for this version."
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
  description = "Retention in days of the forwarder and enrolment controller log groups."
  type        = number
  default     = 30
}

variable "forwarder_log_kms_key_arn" {
  description = "Optional customer-managed KMS key ARN for the forwarder and controller log groups. Its policy must allow the CloudWatch Logs service."
  type        = string
  default     = null
}

variable "firehose_lambda_buffer_size_mb" {
  description = "Buffer size in MiB for each forwarder invocation. Keep it small: records can expand after processing and Lambda accepts 6 MB per synchronous invocation."
  type        = number
  default     = 0.256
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
  description = "Optional customer-managed KMS key ARN for server-side encryption of the Firehose stream. The CloudWatch Logs delivery role is granted use of it."
  type        = string
  default     = null
}

variable "failure_bucket_kms_key_arn" {
  description = "Optional customer-managed KMS key ARN for the failure bucket. When null the bucket uses SSE-S3."
  type        = string
  default     = null
}

variable "failure_retention_days" {
  description = "Days before failed records expire from the failure bucket. They hold the original, unredacted log payload, so keep this short."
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
