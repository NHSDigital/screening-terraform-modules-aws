################################################################
# Cross-variable validations
################################################################

locals {
  # Lambda counts keys plus values in UTF-8 bytes. base64 yields 4 characters per 3 bytes, less one byte per '=' pad.
  forwarder_environment_bytes = sum(concat([0], [
    for key, value in local.forwarder_environment :
    length(base64encode("${key}${value}")) / 4 * 3 - length(regexall("=", base64encode("${key}${value}")))
  ]))
}

resource "terraform_data" "validations" {
  lifecycle {
    precondition {
      condition     = var.log_redaction_config == null || var.log_redaction_config_file == null
      error_message = "Set only one of log_redaction_config and log_redaction_config_file."
    }

    precondition {
      condition     = local.forwarder_environment_bytes <= 4096
      error_message = "The forwarder environment exceeds Lambda's 4 KB limit. Move the redaction rules into a file (log_redaction_config_file) shipped in a layer."
    }

    precondition {
      condition     = var.log_redaction_config_file == null || length(var.lambda_layers) > 0
      error_message = "log_redaction_config_file refers to a path inside the Lambda, so attach the layer that provides it with lambda_layers."
    }
  }
}
