output "sqs_queue_url" {
  description = "SQS queue URL for batch jobs"
  value       = aws_sqs_queue.batch_queue.url
}

output "sqs_dlq_url" {
  description = "SQS Dead Letter Queue URL"
  value       = aws_sqs_queue.dlq.url
}

output "ecr_repository_url" {
  description = "ECR repository URL"
  value       = aws_ecr_repository.batch_processor.repository_url
}

output "s3_bucket_name" {
  description = "S3 bucket name for results"
  value       = aws_s3_bucket.results.id
}

output "ecs_cluster_name" {
  description = "ECS cluster name"
  value       = aws_ecs_cluster.batch.name
}

output "ecs_service_name" {
  description = "ECS service name"
  value       = aws_ecs_service.batch_processor.name
}

output "lambda_function_name" {
  description = "Lambda function name for message producer"
  value       = aws_lambda_function.message_producer.function_name
}

output "cloudwatch_log_group" {
  description = "CloudWatch log group name"
  value       = aws_cloudwatch_log_group.batch_logs.name
}
