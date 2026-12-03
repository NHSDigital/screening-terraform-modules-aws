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

variable "trigger_on_package_timestamp" {
  description = "Whether to rebuild the Lambda package when the local zip's timestamp changes. Set to false for CI/CD runners, which never have the zip locally; otherwise every apply rebuilds the zip with new file mtimes and fails with 'Provider produced inconsistent final plan' on source_code_hash."
  type        = bool
  default     = false
}
