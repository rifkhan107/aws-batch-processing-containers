terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# SNS Topic for Alarms
resource "aws_sns_topic" "batch_alarms" {
  name = "${var.project_name}-batch-alarms"

  tags = {
    Name        = "${var.project_name}-batch-alarms"
    Environment = var.environment
  }
}

resource "aws_sns_topic_subscription" "batch_alarms_email" {
  count     = var.alarm_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.batch_alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# Alarm: DLQ has messages (critical)
resource "aws_cloudwatch_metric_alarm" "dlq_messages" {
  alarm_name          = "${var.project_name}-dlq-has-messages"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Average"
  threshold           = 0
  alarm_description   = "Alert when messages appear in Dead Letter Queue"
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  dimensions = {
    QueueName = var.dlq_name
  }

  tags = {
    Name        = "${var.project_name}-dlq-alarm"
    Environment = var.environment
    Severity    = "critical"
  }
}

# Alarm: Old messages in queue (warning)
resource "aws_cloudwatch_metric_alarm" "old_messages" {
  alarm_name          = "${var.project_name}-old-messages-in-queue"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "ApproximateAgeOfOldestMessage"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Maximum"
  threshold           = 1800  # 30 minutes
  alarm_description   = "Alert when messages are stuck in queue for too long"
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  dimensions = {
    QueueName = var.queue_name
  }

  tags = {
    Name        = "${var.project_name}-old-messages-alarm"
    Environment = var.environment
    Severity    = "warning"
  }
}

# Alarm: Queue depth too high
resource "aws_cloudwatch_metric_alarm" "high_queue_depth" {
  alarm_name          = "${var.project_name}-high-queue-depth"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "ApproximateNumberOfMessagesVisible"
  namespace           = "AWS/SQS"
  period              = 300
  statistic           = "Average"
  threshold           = 1000
  alarm_description   = "Alert when queue depth exceeds threshold"
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  dimensions = {
    QueueName = var.queue_name
  }

  tags = {
    Name        = "${var.project_name}-high-queue-depth"
    Environment = var.environment
    Severity    = "warning"
  }
}

# Alarm: ECS Tasks failing
resource "aws_cloudwatch_metric_alarm" "task_failures" {
  alarm_name          = "${var.project_name}-ecs-task-failures"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "TasksFailed"
  namespace           = "ECS/ContainerInsights"
  period              = 300
  statistic           = "Sum"
  threshold           = 3
  alarm_description   = "Alert when ECS tasks are failing"
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  dimensions = {
    ClusterName = var.ecs_cluster_name
    ServiceName = var.ecs_service_name
  }

  tags = {
    Name        = "${var.project_name}-task-failures"
    Environment = var.environment
    Severity    = "critical"
  }
}

# Alarm: High CPU utilization
resource "aws_cloudwatch_metric_alarm" "high_cpu" {
  alarm_name          = "${var.project_name}-high-cpu-utilization"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "CpuUtilized"
  namespace           = "ECS/ContainerInsights"
  period              = 300
  statistic           = "Average"
  threshold           = 80
  alarm_description   = "Alert when CPU utilization is consistently high"
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  dimensions = {
    ClusterName = var.ecs_cluster_name
    ServiceName = var.ecs_service_name
  }

  tags = {
    Name        = "${var.project_name}-high-cpu"
    Environment = var.environment
    Severity    = "warning"
  }
}

# Alarm: High memory utilization
resource "aws_cloudwatch_metric_alarm" "high_memory" {
  alarm_name          = "${var.project_name}-high-memory-utilization"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "MemoryUtilized"
  namespace           = "ECS/ContainerInsights"
  period              = 300
  statistic           = "Average"
  threshold           = 1500  # MB
  alarm_description   = "Alert when memory utilization is consistently high"
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  dimensions = {
    ClusterName = var.ecs_cluster_name
    ServiceName = var.ecs_service_name
  }

  tags = {
    Name        = "${var.project_name}-high-memory"
    Environment = var.environment
    Severity    = "warning"
  }
}

# Alarm: No tasks running (if expected to have tasks)
resource "aws_cloudwatch_metric_alarm" "no_tasks_running" {
  count               = var.alert_on_zero_tasks ? 1 : 0
  alarm_name          = "${var.project_name}-no-tasks-running"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 3
  metric_name         = "RunningTaskCount"
  namespace           = "ECS/ContainerInsights"
  period              = 300
  statistic           = "Average"
  threshold           = 1
  alarm_description   = "Alert when no tasks are running but queue has messages"
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  dimensions = {
    ClusterName = var.ecs_cluster_name
    ServiceName = var.ecs_service_name
  }

  tags = {
    Name        = "${var.project_name}-no-tasks"
    Environment = var.environment
    Severity    = "critical"
  }
}

# Composite Alarm: System Health
resource "aws_cloudwatch_composite_alarm" "system_unhealthy" {
  alarm_name          = "${var.project_name}-system-unhealthy"
  alarm_description   = "Composite alarm for overall system health"
  actions_enabled     = true
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  alarm_rule = join(" OR ", [
    "ALARM(${aws_cloudwatch_metric_alarm.dlq_messages.alarm_name})",
    "ALARM(${aws_cloudwatch_metric_alarm.task_failures.alarm_name})",
    var.alert_on_zero_tasks ? "ALARM(${aws_cloudwatch_metric_alarm.no_tasks_running[0].alarm_name})" : ""
  ])

  tags = {
    Name        = "${var.project_name}-system-health"
    Environment = var.environment
  }
}

# CloudWatch Logs Metric Filter for Application Errors
resource "aws_cloudwatch_log_metric_filter" "application_errors" {
  name           = "${var.project_name}-application-errors"
  log_group_name = var.log_group_name
  pattern        = "[time, request_id, level = ERROR*, ...]"

  metric_transformation {
    name      = "ApplicationErrors"
    namespace = "${var.project_name}/Application"
    value     = "1"
    default_value = 0
  }
}

# Alarm for Application Errors
resource "aws_cloudwatch_metric_alarm" "application_errors" {
  alarm_name          = "${var.project_name}-application-errors"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "ApplicationErrors"
  namespace           = "${var.project_name}/Application"
  period              = 300
  statistic           = "Sum"
  threshold           = 10
  alarm_description   = "Alert when application errors exceed threshold"
  alarm_actions       = [aws_sns_topic.batch_alarms.arn]

  tags = {
    Name        = "${var.project_name}-app-errors"
    Environment = var.environment
    Severity    = "warning"
  }
}

# Cost Anomaly Detection (optional)
resource "aws_ce_anomaly_monitor" "batch_processing" {
  count             = var.enable_cost_anomaly_detection ? 1 : 0
  name              = "${var.project_name}-cost-monitor"
  monitor_type      = "DIMENSIONAL"
  monitor_dimension = "SERVICE"
}

resource "aws_ce_anomaly_subscription" "batch_processing" {
  count     = var.enable_cost_anomaly_detection ? 1 : 0
  name      = "${var.project_name}-cost-anomaly-subscription"
  frequency = "DAILY"

  monitor_arn_list = [
    aws_ce_anomaly_monitor.batch_processing[0].arn
  ]

  subscriber {
    type    = "SNS"
    address = aws_sns_topic.batch_alarms.arn
  }

  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      values        = ["100"]
      match_options = ["GREATER_THAN_OR_EQUAL"]
    }
  }
}
