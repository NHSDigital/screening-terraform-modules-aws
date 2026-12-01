output "metric_stream_arn" {
  description = "ARN of the CloudWatch metric stream."
  value       = module.metric_stream.metric_stream_arn
}

output "firehose_arn" {
  description = "ARN of the Firehose delivery stream."
  value       = module.firehose.delivery_stream_arn
}

output "forwarder_lambda_arn" {
  description = "ARN of the OTLP metrics forwarder Lambda."
  value       = module.forwarder.lambda_arn
}

output "forwarder_function_name" {
  description = "Name of the OTLP metrics forwarder Lambda."
  value       = module.forwarder.function_name
}

output "forwarder_log_group_name" {
  description = "Name of the forwarder's log group."
  value       = local.forwarder_log_group
}

output "metric_stream_name" {
  description = "Name of the CloudWatch metric stream."
  value       = local.metric_stream_name
}

output "firehose_delivery_stream_name" {
  description = "Name of the Firehose delivery stream, for alarms on its metrics."
  value       = local.delivery_stream_name
}

output "failure_bucket_arn" {
  description = "ARN of the private S3 bucket used by Firehose for retained and failed records."
  value       = module.failure_bucket.bucket_arn
}
