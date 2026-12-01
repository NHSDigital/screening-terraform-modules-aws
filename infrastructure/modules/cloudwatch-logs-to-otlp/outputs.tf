output "firehose_arn" {
  description = "ARN of the CloudWatch Logs Firehose delivery stream."
  value       = module.firehose.delivery_stream_arn
}

output "forwarder_lambda_arn" {
  description = "ARN of the OTLP forwarder Lambda."
  value       = module.forwarder.lambda_arn
}

output "forwarder_function_name" {
  description = "Name of the OTLP forwarder Lambda."
  value       = module.forwarder.function_name
}

output "forwarder_log_group_name" {
  description = "Name of the forwarder's log group. It is excluded from forwarding."
  value       = local.forwarder_log_group
}

output "failure_bucket_arn" {
  description = "ARN of the private S3 bucket used by Firehose for retained and failed records."
  value       = module.failure_bucket.bucket_arn
}

output "failure_bucket_id" {
  description = "Name of the failure bucket."
  value       = module.failure_bucket.bucket_id
}

output "subscription_role_arn" {
  description = "ARN of the role CloudWatch Logs uses to write to Firehose, for subscription filters created outside this module."
  value       = module.iam.role_arns["cloudwatch_logs"]
}

output "subscription_filter_name" {
  description = "Name used for every subscription filter this module and its controller create. Use the same name for filters created elsewhere so a group is not subscribed twice."
  value       = local.subscription_filter_name
}

output "subscription_dlq_arn" {
  description = "ARN of the SQS queue used for EventBridge subscription-controller failures."
  value       = module.subscription_dlq.queue_arn
}

output "subscribed_log_groups" {
  description = "Existing log groups subscribed by this module, with their filter patterns. Groups created later are enrolled by the controller and are not listed."
  value       = local.existing_log_groups
}

output "existing_subscription_filter_names" {
  description = "Map of discovered log-group names to their subscription-filter names."
  value       = { for log_group, filter in module.existing_group_subscriptions : log_group => filter.subscription_filter_name }
}

output "future_subscription_event_rule_arn" {
  description = "ARN of the EventBridge rule used for future log groups, or null when future enrolment is disabled."
  value       = module.this.enabled && var.subscribe_future_log_groups ? module.future_group_subscriptions[0].event_rule_arn : null
}
