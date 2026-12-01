mock_provider "aws" {
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::111111111111:role/mock"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111111111111"
      arn        = "arn:aws:iam::111111111111:role/mock"
    }
  }

  mock_data "aws_iam_session_context" {
    defaults = {
      issuer_arn = "arn:aws:iam::111111111111:role/mock"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  service     = "bcss"
  environment = "test"
  stack       = "account"
  name        = "example"
  label_order = ["service", "environment", "stack", "name"]

  handler_prefix       = "function"
  function_description = "Example"
  python_version       = "python3.12"
  source_path          = "../../lambdas/otel_cw_logs_python"
}

run "plain_source_path_is_passed_through_unchanged" {
  command = plan

  assert {
    condition     = local.source_path == "../../lambdas/otel_cw_logs_python"
    error_message = "Without bundle_files the source path must stay a plain string, so existing consumers see no change."
  }
}

run "bundle_files_build_wheels_for_the_target_architecture" {
  command = plan

  variables {
    bundle_files  = ["function.py"]
    architectures = ["arm64"]
  }

  assert {
    condition     = local.source_path[0].path == "../../lambdas/otel_cw_logs_python"
    error_message = "The bundle must be built from the configured source directory."
  }

  assert {
    condition     = strcontains(local.source_path[0].commands[0], "--platform manylinux2014_aarch64") && strcontains(local.source_path[0].commands[0], "--python-version 3.12")
    error_message = "Dependencies must be built for the Lambda architecture and Python version, not the build host."
  }

  assert {
    condition     = local.source_path[0].commands[1] == ":zip"
    error_message = "The temporary build directory must be what gets zipped."
  }
}

run "bundle_defaults_to_x86_64_like_lambda" {
  command = plan

  variables {
    bundle_files = ["function.py"]
  }

  assert {
    condition     = strcontains(local.source_path[0].commands[0], "--platform manylinux2014_x86_64")
    error_message = "Without architectures the function runs on x86_64, so wheels must match."
  }
}

run "rejects_unsafe_bundle_file_names" {
  command = plan

  variables {
    bundle_files = ["function.py; rm -rf /"]
  }

  expect_failures = [var.bundle_files]
}

run "rejects_unknown_architecture" {
  command = plan

  variables {
    architectures = ["mips"]
  }

  expect_failures = [var.architectures]
}
