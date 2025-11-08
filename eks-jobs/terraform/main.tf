terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.20"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# EKS Cluster Data Source (assumes cluster already exists)
# If you need to create the cluster, use eksctl or add EKS module
data "aws_eks_cluster" "cluster" {
  name = var.eks_cluster_name
}

data "aws_eks_cluster_auth" "cluster" {
  name = var.eks_cluster_name
}

provider "kubernetes" {
  host                   = data.aws_eks_cluster.cluster.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.cluster.certificate_authority[0].data)
  token                  = data.aws_eks_cluster_auth.cluster.token
}

# S3 Bucket for batch job results
resource "aws_s3_bucket" "batch_results" {
  bucket = "${var.project_name}-results-${data.aws_caller_identity.current.account_id}"

  tags = {
    Name        = "${var.project_name}-results"
    Environment = var.environment
  }
}

resource "aws_s3_bucket_versioning" "batch_results" {
  bucket = aws_s3_bucket.batch_results.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "batch_results" {
  bucket = aws_s3_bucket.batch_results.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# ECR Repository
resource "aws_ecr_repository" "batch_processor" {
  name                 = "${var.project_name}-processor"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name        = "${var.project_name}-processor"
    Environment = var.environment
  }
}

# IAM Role for Service Account (IRSA)
resource "aws_iam_role" "batch_processor" {
  name = "${var.project_name}-batch-processor-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Federated = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/${replace(data.aws_eks_cluster.cluster.identity[0].oidc[0].issuer, "https://", "")}"
        }
        Action = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "${replace(data.aws_eks_cluster.cluster.identity[0].oidc[0].issuer, "https://", "")}:sub" = "system:serviceaccount:${var.k8s_namespace}:batch-processor-sa"
            "${replace(data.aws_eks_cluster.cluster.identity[0].oidc[0].issuer, "https://", "")}:aud" = "sts.amazonaws.com"
          }
        }
      }
    ]
  })

  tags = {
    Name        = "${var.project_name}-batch-processor-role"
    Environment = var.environment
  }
}

# IAM Policy for Batch Processor
resource "aws_iam_role_policy" "batch_processor" {
  name = "${var.project_name}-batch-processor-policy"
  role = aws_iam_role.batch_processor.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:PutObject",
          "s3:GetObject",
          "s3:ListBucket",
          "s3:DeleteObject"
        ]
        Resource = [
          aws_s3_bucket.batch_results.arn,
          "${aws_s3_bucket.batch_results.arn}/*"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "logs:CreateLogGroup",
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "arn:aws:logs:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:log-group:/aws/eks/${var.eks_cluster_name}/*"
      }
    ]
  })
}

# Kubernetes Namespace
resource "kubernetes_namespace" "batch" {
  count = var.create_namespace ? 1 : 0

  metadata {
    name = var.k8s_namespace

    labels = {
      name        = var.k8s_namespace
      environment = var.environment
    }
  }
}

# Kubernetes Service Account with IRSA annotation
resource "kubernetes_service_account" "batch_processor" {
  metadata {
    name      = "batch-processor-sa"
    namespace = var.k8s_namespace

    annotations = {
      "eks.amazonaws.com/role-arn" = aws_iam_role.batch_processor.arn
    }

    labels = {
      app = "batch-processor"
    }
  }

  depends_on = [kubernetes_namespace.batch]
}

# ConfigMap for batch configuration
resource "kubernetes_config_map" "batch_config" {
  metadata {
    name      = "batch-config"
    namespace = var.k8s_namespace
  }

  data = {
    s3_bucket = aws_s3_bucket.batch_results.id
    log_level = "INFO"
    aws_region = data.aws_region.current.name
  }

  depends_on = [kubernetes_namespace.batch]
}

# Example: Kubernetes CronJob for daily reports
resource "kubernetes_cron_job_v1" "daily_report" {
  count = var.create_example_cronjob ? 1 : 0

  metadata {
    name      = "daily-report-job"
    namespace = var.k8s_namespace

    labels = {
      app           = "batch-processor"
      schedule-type = "daily"
    }
  }

  spec {
    schedule                      = "0 2 * * *"  # 2 AM UTC daily
    timezone                      = "UTC"
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 3
    failed_jobs_history_limit     = 3
    starting_deadline_seconds     = 300

    job_template {
      metadata {
        labels = {
          app      = "batch-processor"
          job-type = "scheduled-report"
        }
      }

      spec {
        backoff_limit              = 2
        ttl_seconds_after_finished = 86400

        template {
          metadata {
            labels = {
              app      = "batch-processor"
              job-type = "scheduled-report"
            }
          }

          spec {
            restart_policy       = "OnFailure"
            service_account_name = kubernetes_service_account.batch_processor.metadata[0].name

            container {
              name  = "processor"
              image = "${aws_ecr_repository.batch_processor.repository_url}:latest"

              env {
                name  = "JOB_TYPE"
                value = "report-generation"
              }

              env {
                name = "JOB_ID"
                value_from {
                  field_ref {
                    field_path = "metadata.name"
                  }
                }
              }

              env {
                name = "S3_BUCKET"
                value_from {
                  config_map_key_ref {
                    name = kubernetes_config_map.batch_config.metadata[0].name
                    key  = "s3_bucket"
                  }
                }
              }

              env {
                name  = "INPUT_DATA"
                value = "{\"report_type\": \"daily\"}"
              }

              resources {
                requests = {
                  cpu    = "500m"
                  memory = "1Gi"
                }
                limits = {
                  cpu    = "1000m"
                  memory = "2Gi"
                }
              }

              security_context {
                run_as_non_root = true
                run_as_user     = 1000
              }
            }
          }
        }
      }
    }
  }

  depends_on = [
    kubernetes_service_account.batch_processor,
    kubernetes_config_map.batch_config
  ]
}

# CloudWatch Log Group for Container Insights (if not already created)
resource "aws_cloudwatch_log_group" "eks_batch" {
  name              = "/aws/eks/${var.eks_cluster_name}/batch-jobs"
  retention_in_days = 7

  tags = {
    Name        = "${var.project_name}-batch-logs"
    Environment = var.environment
  }
}
