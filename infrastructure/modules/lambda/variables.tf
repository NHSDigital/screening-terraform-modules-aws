variable "function_name" {
  description = "Optional explicit name for the Lambda function. When null, the module uses module.this.id from context.tf."
  type        = string
  default     = null

  validation {
    condition     = var.function_name == null || length(trimspace(var.function_name)) > 0
    error_message = "function_name must be null or a non-empty string when specified."
  }
}

variable "python_version" {
  description = "The Python version to use for the Lambda function"
  type        = string
}

variable "handler_prefix" {
  description = "The prefix for the Lambda handler function"
  type        = string
}

variable "handler" {
  description = "Optional fully qualified Lambda handler. When null, the module uses <handler_prefix>.lambda_handler."
  type        = string
  default     = null
}

variable "function_description" {
  description = "The description for the Lambda function"
  type        = string
}

variable "environment_variables" {
  description = "Values to set in the Lambda function environment"
  type        = map(string)
  default     = {}
}

variable "layers" {
  description = "List of Lambda Layer ARNs to attach to the function"
  type        = list(string)
  default     = []
}

variable "vpc_subnet_ids" {
  description = "List of VPC subnet IDs for the Lambda function"
  type        = list(string)
  default     = []
}

variable "vpc_security_group_ids" {
  description = "List of VPC security group IDs for the Lambda function"
  type        = list(string)
  default     = []
}

variable "timeout" {
  description = "Timeout for the Lambda function in seconds"
  type        = number
  default     = 120
}

variable "attach_default_policies" {
  description = "Whether to attach the four legacy AWS-managed execution policies. Disable this when supplying a least-privilege execution_policy_json."
  type        = bool
  default     = true
}

variable "attach_cloudwatch_logs_policy" {
  description = "Whether the upstream Lambda module attaches its default CloudWatch Logs policy. Disable this when log permissions are included in execution_policy_json."
  type        = bool
  default     = true
}

variable "execution_policy_json" {
  description = "Optional JSON IAM policy document attached inline to the Lambda execution role."
  type        = string
  default     = null

  validation {
    condition     = var.execution_policy_json == null || can(jsondecode(var.execution_policy_json))
    error_message = "execution_policy_json must be valid JSON when specified."
  }
}

variable "source_path" {
  description = <<-EOT
    Optional override for the directory containing the Lambda's source code.
    Resolved relative to the root module (the stack) at plan/apply time.

    When null (default), the module falls back to the historical layout
    `../../lambdas/<handler_prefix>/`, which expects sources under a top-level
    `infrastructure_v2/lambdas/` directory.

    Set this to keep a stack's Lambda source co-located with the stack,
    e.g. source_path = "lambdas/slack-notifier".
  EOT
  type        = string
  default     = null
}

variable "bundle_files" {
  description = <<-EOT
    Optional list of files (relative to source_path) to package together with the dependencies
    in requirements.txt, installed as manylinux wheels for the function's architecture and Python
    version. Use this for dependencies with compiled extensions (e.g. grpcio, protobuf), which
    would otherwise be built for the machine running Terraform. Requires python3 with pip on that
    machine. When null (default), source_path is packaged as before.
  EOT
  type        = list(string)
  default     = null

  validation {
    condition     = var.bundle_files == null || (length(var.bundle_files) > 0 && alltrue([for f in var.bundle_files : can(regex("^[A-Za-z0-9._/-]+$", f))]))
    error_message = "bundle_files must be a non-empty list of simple relative file names."
  }
}

variable "architectures" {
  description = "Instruction set architecture, [\"x86_64\"] or [\"arm64\"]. When null, the Lambda default (x86_64) applies."
  type        = list(string)
  default     = null

  validation {
    condition     = var.architectures == null || (length(var.architectures) == 1 && contains(["x86_64", "arm64"], var.architectures[0]))
    error_message = "architectures must be null, [\"x86_64\"] or [\"arm64\"]."
  }
}

variable "memory_size" {
  description = "Memory in MB available to the function at runtime."
  type        = number
  default     = 128

  validation {
    condition     = var.memory_size >= 128 && var.memory_size <= 10240
    error_message = "memory_size must be between 128 and 10240."
  }
}

variable "reserved_concurrent_executions" {
  description = "Reserved concurrent executions. -1 removes the limit and 0 stops the function being invoked."
  type        = number
  default     = -1

  validation {
    condition     = var.reserved_concurrent_executions >= -1
    error_message = "reserved_concurrent_executions must be -1 or greater."
  }
}

variable "publish" {
  description = "Whether to publish a new Lambda version on each change, so callers can target an alias."
  type        = bool
  default     = false
}

variable "cloudwatch_logs_retention_in_days" {
  description = "Retention in days of the function's log group, which this module creates. When null, log events never expire."
  type        = number
  default     = null

  validation {
    condition     = var.cloudwatch_logs_retention_in_days == null || contains([1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1827, 3653], var.cloudwatch_logs_retention_in_days)
    error_message = "cloudwatch_logs_retention_in_days must be null or a valid CloudWatch Logs retention period."
  }
}

variable "cloudwatch_logs_kms_key_id" {
  description = "Optional customer-managed KMS key ARN for the function's log group."
  type        = string
  default     = null
}
