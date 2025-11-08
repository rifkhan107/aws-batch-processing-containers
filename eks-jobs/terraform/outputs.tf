output "ecr_repository_url" {
  description = "ECR repository URL"
  value       = aws_ecr_repository.batch_processor.repository_url
}

output "s3_bucket_name" {
  description = "S3 bucket for batch results"
  value       = aws_s3_bucket.batch_results.id
}

output "iam_role_arn" {
  description = "IAM role ARN for service account"
  value       = aws_iam_role.batch_processor.arn
}

output "service_account_name" {
  description = "Kubernetes service account name"
  value       = kubernetes_service_account.batch_processor.metadata[0].name
}

output "namespace" {
  description = "Kubernetes namespace"
  value       = var.k8s_namespace
}

output "kubectl_config_command" {
  description = "Command to configure kubectl"
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${var.eks_cluster_name}"
}
