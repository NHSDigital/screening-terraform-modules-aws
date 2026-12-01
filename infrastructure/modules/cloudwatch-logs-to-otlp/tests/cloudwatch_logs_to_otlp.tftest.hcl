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

override_data {
  target = data.aws_cloudwatch_log_groups.existing["/bcss/"]
  values = {
    log_group_names = [
      "/bcss/test/application/nft-1/bcss-web",
      "/bcss/test/shared/default/vpc/flow-logs",
      "/bcss/test/shared/default/network-firewall/alert-logs",
    ]
  }
}

override_data {
  target = data.aws_cloudwatch_log_groups.existing["/aws/lambda/"]
  values = {
    log_group_names = [
      "/aws/lambda/bcss-test-account-default-slack-notifier",
      "/aws/lambda/aws-controltower-NotificationForwarder",
      # The forwarder's own group; module.this.id is bcss-test-account-default-odin
      "/aws/lambda/bcss-test-account-default-odin-otel-logs",
    ]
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
  log_group_prefixes = ["/bcss/", "/aws/lambda/"]
}

run "defaults_pass_the_documented_environment_to_the_forwarder" {
  command = plan

  variables {
    otel_resource_attributes = {
      "service.namespace"      = "bcss"
      "deployment.environment" = "test"
    }
  }

  assert {
    condition     = local.forwarder_environment["OTLP_ENDPOINT"] == "grpcs://otel-grpc-nonprod.monitoring.national.nhs.uk:443"
    error_message = "The OTLP endpoint must reach the forwarder unchanged."
  }

  assert {
    condition     = jsondecode(local.forwarder_environment["OTLP_AUTH_TOKEN_SECRET_ID_MAP"]).default == "arn:aws:secretsmanager:eu-west-2:111111111111:secret:bcss/test/odin/otlp-token-AbCdEf"
    error_message = "Tokens must be passed as secret references, never as values."
  }

  assert {
    condition     = local.forwarder_environment["OTEL_RESOURCE_ATTRIBUTES"] == "deployment.environment=test,service.namespace=bcss"
    error_message = "Resource attributes must be passed as sorted key=value pairs."
  }

  assert {
    condition     = !contains(keys(local.forwarder_environment), "OTLP_AUTH_TOKEN") && !contains(keys(local.forwarder_environment), "OTLP_AUTH_TOKEN_MAP")
    error_message = "Plaintext token variables must never be set."
  }

  assert {
    condition     = !contains(keys(local.forwarder_environment), "LOG_REDACTION_CONFIG") && !contains(keys(local.forwarder_environment), "HASH_SALT")
    error_message = "Optional settings must be absent when unset."
  }
}

run "optional_settings_are_passed_through" {
  command = plan

  variables {
    log_group_regexes             = ["^/bcss/[^/]+/[^/]+/[^/]+/(?P<service__name>[^/]+)$", "^/aws/(?:lambda|ecs)/(?P<service__name>.+)$"]
    log_group_resource_attributes = { "^/aws/lambda/" = "cloud.platform=aws_lambda" }
    log_line_json_paths           = "severity.text=level"
    log_redaction_config          = [{ regex = "[0-9]{3} ?[0-9]{3} ?[0-9]{4}", replacement = "[NHS_NUMBER]", log_group = "^/bcss/" }]
    hash_salt                     = "not-a-real-salt"
    otlp_log_batch_details        = true
    rate_limit                    = 5
  }

  assert {
    condition     = length(jsondecode(local.forwarder_environment["LOG_GROUP_REGEX"])) == 2
    error_message = "Multiple log group patterns must be passed as a JSON array."
  }

  assert {
    condition     = jsondecode(local.forwarder_environment["LOG_REDACTION_CONFIG"])[0].replacement == "[NHS_NUMBER]"
    error_message = "Redaction rules given as HCL must be encoded as JSON."
  }

  assert {
    condition     = local.forwarder_environment["OTLP_LOG_BATCH_DETAILS"] == "true" && local.forwarder_environment["RATE_LIMIT"] == "5"
    error_message = "Batch details and rate limit must be passed as strings."
  }
}

run "forwarder_own_log_group_is_never_subscribed" {
  command = plan

  assert {
    condition     = !contains(keys(local.existing_log_groups), local.forwarder_log_group)
    error_message = "Subscribing the forwarder to its own logs would create a feedback loop."
  }

  assert {
    condition     = contains(local.excluded_log_groups, local.forwarder_log_group)
    error_message = "The forwarder log group must be in the exclusion list passed to the controller."
  }

  assert {
    condition     = contains(keys(local.existing_log_groups), "/bcss/test/application/nft-1/bcss-web") && contains(keys(local.existing_log_groups), "/aws/lambda/bcss-test-account-default-slack-notifier")
    error_message = "Other matching log groups must still be subscribed."
  }
}

run "exclusions_and_filter_patterns_follow_the_longest_prefix" {
  command = plan

  variables {
    log_group_prefixes = ["/bcss/", "/bcss/test/shared/default/vpc/", "/aws/lambda/"]
    prefix_filter_patterns = {
      "/bcss/test/shared/default/vpc/" = "REJECT"
    }
    prefix_exclude_regexes = {
      "/aws/lambda/" = ["^/aws/lambda/aws-controltower-"]
    }
    exclude_log_group_names = ["/bcss/test/shared/default/network-firewall/alert-logs"]
  }

  assert {
    condition     = local.existing_log_groups["/bcss/test/shared/default/vpc/flow-logs"] == "REJECT"
    error_message = "Flow logs must use the REJECT-only pattern of the longest matching prefix."
  }

  assert {
    condition     = local.existing_log_groups["/bcss/test/application/nft-1/bcss-web"] == ""
    error_message = "Groups without a specific pattern must use the default pattern."
  }

  assert {
    condition     = !contains(keys(local.existing_log_groups), "/aws/lambda/aws-controltower-NotificationForwarder")
    error_message = "Prefix exclusion regexes must remove matching groups."
  }

  assert {
    condition     = !contains(keys(local.existing_log_groups), "/bcss/test/shared/default/network-firewall/alert-logs")
    error_message = "Exact-name exclusions must remove matching groups."
  }
}

run "one_filter_name_is_used_for_every_subscription" {
  command = plan

  assert {
    condition     = alltrue([for name in values(module.existing_group_subscriptions) : name.subscription_filter_name == local.subscription_filter_name])
    error_message = "Existing groups must use the shared filter name, otherwise groups enrolled later are subscribed twice."
  }

  assert {
    condition     = output.subscription_filter_name == local.subscription_filter_name
    error_message = "The shared filter name must be exported for filters created elsewhere."
  }
}

run "rejects_plaintext_or_malformed_secret_references" {
  command = plan

  variables {
    otlp_auth_token_secret_arns = { default = "not-an-arn" }
  }

  expect_failures = [var.otlp_auth_token_secret_arns]
}

run "rejects_default_token_missing" {
  command = plan

  variables {
    otlp_auth_token_secret_arns = { other = "arn:aws:secretsmanager:eu-west-2:111111111111:secret:other-AbCdEf" }
  }

  expect_failures = [var.otlp_auth_token_secret_arns]
}

run "rejects_invalid_log_group_regex" {
  command = plan

  variables {
    log_group_regexes = ["(unclosed"]
  }

  expect_failures = [var.log_group_regexes]
}

run "rejects_two_redaction_sources" {
  command = plan

  variables {
    log_redaction_config      = [{ regex = "x" }]
    log_redaction_config_file = "/opt/redaction.json"
    lambda_layers             = ["arn:aws:lambda:eu-west-2:111111111111:layer:rules:1"]
  }

  expect_failures = [terraform_data.validations]
}

run "redaction_file_requires_a_layer" {
  command = plan

  variables {
    log_redaction_config_file = "/opt/redaction.json"
  }

  expect_failures = [terraform_data.validations]
}

run "rejects_environment_over_the_lambda_limit" {
  command = plan

  variables {
    additional_env_vars = { PADDING = join("", [for i in range(1000) : "xxxxx"]) }
  }

  expect_failures = [terraform_data.validations]
}
