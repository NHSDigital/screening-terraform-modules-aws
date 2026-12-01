mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "eu-west-2"
      name   = "eu-west-2"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111111111111"
      arn        = "arn:aws:iam::111111111111:role/mock"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_iam_session_context" {
    defaults = {
      issuer_arn = "arn:aws:iam::111111111111:role/mock"
    }
  }
}

variables {
  service     = "bcss"
  environment = "test"
  stack       = "account"
  workspace   = "default"
  name        = "odin"
  label_order = ["service", "environment", "stack", "workspace", "name"]

  otlp_endpoint = "grpcs://otel-grpc-nonprod.monitoring.national.nhs.uk:443"
  otlp_auth_token_secret_arns = {
    default = "arn:aws:secretsmanager:eu-west-2:111111111111:secret:bcss/test/odin/otlp-token-AbCdEf"
  }
}

run "defaults_pass_secret_references_not_values" {
  command = plan

  variables {
    otel_resource_attributes = {
      "service.namespace"      = "bcss"
      "deployment.environment" = "test"
    }
  }

  assert {
    condition     = jsondecode(local.forwarder_environment["OTLP_AUTH_TOKEN_SECRET_ID_MAP"]).default == "arn:aws:secretsmanager:eu-west-2:111111111111:secret:bcss/test/odin/otlp-token-AbCdEf"
    error_message = "Tokens must be passed as secret references, never as values."
  }

  assert {
    condition     = local.forwarder_environment["METRIC_FORMAT"] == "prom" && !contains(keys(local.forwarder_environment), "KEEP_METRICS_REGEX")
    error_message = "Defaults must use Prometheus-style names and leave the optional filters unset."
  }

  assert {
    condition     = local.forwarder_environment["OTEL_RESOURCE_ATTRIBUTES"] == "deployment.environment=test,service.namespace=bcss"
    error_message = "Resource attributes must be passed as sorted key=value pairs."
  }
}

run "optional_settings_are_passed_through" {
  command = plan

  variables {
    keep_metrics_regex            = "^aws_(ecs|alb)_"
    exclude_metrics_regex         = "_p99$"
    otel_attribute_auth_token_map = { "deployment.environment=prod" = "default" }
  }

  assert {
    condition     = local.forwarder_environment["KEEP_METRICS_REGEX"] == "^aws_(ecs|alb)_" && local.forwarder_environment["EXCLUDE_METRICS_REGEX"] == "_p99$"
    error_message = "Metric name filters must reach the forwarder."
  }

  assert {
    condition     = jsondecode(local.forwarder_environment["OTEL_ATTRIBUTE_AUTH_TOKEN_MAP"])["deployment.environment=prod"] == "default"
    error_message = "Token selectors must be passed as JSON."
  }
}

run "rejects_secret_values_in_place_of_references" {
  command = plan

  variables {
    otlp_auth_token_secret_arns = { default = "eyJhbGciOiJIUzI1NiJ9.plaintext-token" }
  }

  expect_failures = [var.otlp_auth_token_secret_arns]
}

run "rejects_unsupported_metric_format" {
  command = plan

  variables {
    metric_format = "json"
  }

  expect_failures = [var.metric_format]
}
