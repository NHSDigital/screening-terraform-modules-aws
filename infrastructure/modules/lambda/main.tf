###############
# lambda      #
###############

module "lambda_function" {
  source = "terraform-aws-modules/lambda/aws"
  # downgrade version as workaround for bug https://github.com/terraform-aws-modules/terraform-aws-lambda/issues/733
  version = "8.8.0"

  create = module.this.enabled

  function_name                  = local.function_name
  description                    = var.function_description
  handler                        = var.handler != null ? var.handler : "${var.handler_prefix}.lambda_handler"
  runtime                        = var.python_version
  source_path                    = local.source_path
  timeout                        = var.timeout
  architectures                  = var.architectures
  memory_size                    = var.memory_size
  reserved_concurrent_executions = var.reserved_concurrent_executions
  publish                        = var.publish
  layers                         = var.layers
  environment_variables          = var.environment_variables
  vpc_subnet_ids                 = var.vpc_subnet_ids
  vpc_security_group_ids         = var.vpc_security_group_ids
  attach_cloudwatch_logs_policy  = var.attach_cloudwatch_logs_policy

  cloudwatch_logs_retention_in_days = var.cloudwatch_logs_retention_in_days
  cloudwatch_logs_kms_key_id        = var.cloudwatch_logs_kms_key_id

  # Tags — automatically populated from context
  tags = module.this.tags
}

resource "aws_iam_role_policy" "execution" {
  count = module.this.enabled && var.execution_policy_json != null ? 1 : 0

  name   = "${local.function_name}-execution"
  role   = module.lambda_function.lambda_role_name
  policy = var.execution_policy_json
}

###############
# IAM Policy  #
###############

resource "aws_iam_role_policy_attachment" "vpc_access_execution" {
  count      = module.this.enabled && var.attach_default_policies ? 1 : 0
  role       = module.lambda_function.lambda_role_name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy_attachment" "lambda_to_cw_policy" {
  count      = module.this.enabled && var.attach_default_policies ? 1 : 0
  role       = module.lambda_function.lambda_role_name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy_attachment" "push_to_cloudwatch" {
  count      = module.this.enabled && var.attach_default_policies ? 1 : 0
  role       = module.lambda_function.lambda_role_name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonAPIGatewayPushToCloudWatchLogs"
}

resource "aws_iam_role_policy_attachment" "sqs" {
  count      = module.this.enabled && var.attach_default_policies ? 1 : 0
  role       = module.lambda_function.lambda_role_name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaSQSQueueExecutionRole"
}

moved {
  from = aws_iam_role_policy_attachment.vpc_access_execution
  to   = aws_iam_role_policy_attachment.vpc_access_execution[0]
}

moved {
  from = aws_iam_role_policy_attachment.lambda_to_cw_policy
  to   = aws_iam_role_policy_attachment.lambda_to_cw_policy[0]
}

moved {
  from = aws_iam_role_policy_attachment.push_to_cloudwatch
  to   = aws_iam_role_policy_attachment.push_to_cloudwatch[0]
}

moved {
  from = aws_iam_role_policy_attachment.sqs
  to   = aws_iam_role_policy_attachment.sqs[0]
}
