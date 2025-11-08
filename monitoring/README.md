# Monitoring and Observability for Batch Processing

Comprehensive monitoring setup for AWS container-based batch processing workloads.

## Overview

This directory contains monitoring configurations for:
- CloudWatch Dashboards
- CloudWatch Alarms
- Log Insights queries
- Custom metrics
- Cost monitoring

## Components

### 1. CloudWatch Dashboard

The dashboard provides a single-pane view of your batch processing system:

**Metrics Included**:
- SQS queue depth and message age
- ECS task count and scaling
- CPU and memory utilization
- Message throughput
- Error logs

**Deploy Dashboard**:
```bash
cd cloudwatch-dashboards

# Create dashboard
aws cloudwatch put-dashboard \
  --dashboard-name batch-processing-dashboard \
  --dashboard-body file://batch-monitoring-dashboard.json

# View dashboard
echo "Dashboard URL: https://console.aws.amazon.com/cloudwatch/home?region=us-east-1#dashboards:name=batch-processing-dashboard"
```

### 2. CloudWatch Alarms

Pre-configured alarms for critical metrics:

**Alarms Included**:
- ✅ DLQ has messages (Critical)
- ⚠️ Old messages in queue (Warning)
- ⚠️ High queue depth (Warning)
- ✅ ECS tasks failing (Critical)
- ⚠️ High CPU utilization (Warning)
- ⚠️ High memory utilization (Warning)
- ✅ No tasks running (Critical, optional)
- ⚠️ Application errors (Warning)

**Deploy Alarms**:
```bash
cd alarms

terraform init

terraform apply \
  -var="queue_name=ecs-sqs-batch-batch-queue" \
  -var="dlq_name=ecs-sqs-batch-batch-dlq" \
  -var="ecs_cluster_name=ecs-sqs-batch-cluster" \
  -var="ecs_service_name=ecs-sqs-batch-processor-service" \
  -var="log_group_name=/ecs/ecs-sqs-batch-sqs-processor" \
  -var="alarm_email=your-email@example.com"
```

## CloudWatch Logs Insights Queries

### Query 1: Error Analysis

```sql
fields @timestamp, @message
| filter @message like /ERROR/
| stats count(*) as error_count by bin(5m)
| sort @timestamp desc
```

### Query 2: Job Completion Time

```sql
fields @timestamp, @message
| filter @message like /completed/
| parse @message "processing_time_seconds: *}" as duration
| stats avg(duration) as avg_duration, max(duration) as max_duration
```

### Query 3: Jobs by Status

```sql
fields @timestamp, @message
| filter @message like /Job/
| parse @message "status: *," as status
| stats count(*) by status
```

### Query 4: Top Errors

```sql
fields @timestamp, @message
| filter @message like /ERROR/
| parse @message "*ERROR*: *" as prefix, error_msg
| stats count(*) as error_count by error_msg
| sort error_count desc
| limit 10
```

### Query 5: Processing Rate

```sql
fields @timestamp
| filter @message like /Messages Processed/
| parse @message "Messages Processed: *" as processed
| stats sum(processed) by bin(1h)
```

### Query 6: Failed Messages

```sql
fields @timestamp, @message
| filter @message like /Failed/
| display @timestamp, @message
| sort @timestamp desc
| limit 50
```

## Custom Application Metrics

### Publishing Custom Metrics from Your Application

**Python Example**:
```python
import boto3
from datetime import datetime

cloudwatch = boto3.client('cloudwatch')

def publish_metric(metric_name, value, unit='Count'):
    cloudwatch.put_metric_data(
        Namespace='BatchProcessing/Custom',
        MetricData=[
            {
                'MetricName': metric_name,
                'Value': value,
                'Unit': unit,
                'Timestamp': datetime.utcnow(),
                'Dimensions': [
                    {
                        'Name': 'JobType',
                        'Value': os.environ.get('JOB_TYPE', 'unknown')
                    }
                ]
            }
        ]
    )

# Example usage
publish_metric('JobsProcessed', 1, 'Count')
publish_metric('ProcessingDuration', duration_seconds, 'Seconds')
publish_metric('RecordsProcessed', record_count, 'Count')
```

**Useful Custom Metrics**:
- Jobs processed per type
- Average processing duration
- Records processed
- Success/failure rates
- Custom business metrics

## Container Insights

Enable for detailed container-level metrics:

```bash
# Enable Container Insights on ECS cluster (if not already enabled)
aws ecs update-cluster-settings \
  --cluster your-cluster-name \
  --settings name=containerInsights,value=enabled

# For EKS, install CloudWatch agent
kubectl apply -f https://raw.githubusercontent.com/aws-samples/amazon-cloudwatch-container-insights/latest/k8s-deployment-manifest-templates/deployment-mode/daemonset/container-insights-monitoring/quickstart/cwagent-fluentd-quickstart.yaml
```

**Available Metrics**:
- CPU and memory utilization
- Network I/O
- Disk I/O
- Task/pod counts
- Service-level metrics

## Cost Monitoring

### 1. Cost Explorer Tags

Tag your resources for cost tracking:

```hcl
tags = {
  Project     = "batch-processing"
  CostCenter  = "data-engineering"
  Environment = "production"
}
```

### 2. Cost Anomaly Detection

Enable via Terraform in alarms module:

```bash
terraform apply -var="enable_cost_anomaly_detection=true"
```

### 3. Cost Dashboard

Create a custom cost dashboard:

```bash
# Get cost and usage data
aws ce get-cost-and-usage \
  --time-period Start=2024-01-01,End=2024-01-31 \
  --granularity MONTHLY \
  --metrics UnblendedCost \
  --group-by Type=TAG,Key=Project
```

## Alerting Best Practices

### Severity Levels

**Critical** (Page immediately):
- DLQ has messages
- All tasks failed
- System completely down

**Warning** (Notify, investigate soon):
- High queue age
- High resource utilization
- Elevated error rates

**Info** (Log for review):
- Scaling events
- Deployments
- Configuration changes

### Alert Fatigue Prevention

1. **Set appropriate thresholds**:
   ```hcl
   evaluation_periods = 2  # Don't alert on single spike
   ```

2. **Use composite alarms**:
   ```hcl
   alarm_rule = "ALARM(high_cpu) AND ALARM(high_memory)"
   ```

3. **Implement quiet hours** (if applicable):
   ```bash
   # Disable alarms during maintenance
   aws cloudwatch disable-alarm-actions --alarm-names alarm1 alarm2

   # Re-enable after maintenance
   aws cloudwatch enable-alarm-actions --alarm-names alarm1 alarm2
   ```

## Distributed Tracing with X-Ray

### Enable X-Ray Tracing

**ECS Task Definition**:
```json
{
  "containerDefinitions": [
    {
      "name": "xray-daemon",
      "image": "amazon/aws-xray-daemon",
      "cpu": 32,
      "memoryReservation": 256,
      "portMappings": [
        {
          "containerPort": 2000,
          "protocol": "udp"
        }
      ]
    }
  ]
}
```

**Application Code** (Python):
```python
from aws_xray_sdk.core import xray_recorder
from aws_xray_sdk.core import patch_all

patch_all()  # Auto-instrument boto3, requests, etc.

@xray_recorder.capture('process_message')
def process_message(message):
    # Your processing logic
    pass
```

## Performance Monitoring

### Key Performance Indicators (KPIs)

1. **Throughput**:
   - Messages processed per minute
   - Jobs completed per hour

2. **Latency**:
   - Average processing time per message
   - Queue age (time from send to process)

3. **Error Rate**:
   - Failed messages / Total messages
   - DLQ message count

4. **Resource Efficiency**:
   - CPU utilization
   - Memory utilization
   - Cost per job

### Sample KPI Dashboard Query

```sql
-- Processing throughput
fields @timestamp
| filter @message like /completed/
| stats count(*) as jobs_completed by bin(5m)

-- Error rate
fields @timestamp
| stats
    sum(@message like /ERROR/) as errors,
    count(*) as total
| eval error_rate = errors / total * 100
```

## Log Retention Strategy

**Recommendation**:
- **Hot logs** (7 days): High-frequency queries, troubleshooting
- **Warm logs** (30 days): Compliance, occasional analysis
- **Cold logs** (1 year): Archive to S3, long-term compliance

**Implementation**:
```hcl
resource "aws_cloudwatch_log_group" "batch" {
  retention_in_days = 7  # Adjust based on needs
}

# Archive to S3 for long-term retention
resource "aws_cloudwatch_log_subscription_filter" "s3_archive" {
  name            = "archive-to-s3"
  log_group_name  = aws_cloudwatch_log_group.batch.name
  filter_pattern  = ""
  destination_arn = aws_kinesis_firehose_delivery_stream.logs_to_s3.arn
}
```

## Troubleshooting Monitoring Issues

### Dashboard Not Showing Data

1. Check metric namespaces match your resources
2. Verify time range selection
3. Confirm Container Insights is enabled
4. Check IAM permissions for CloudWatch

### Alarms Not Triggering

1. Verify alarm state: `aws cloudwatch describe-alarms`
2. Check metric data exists: `aws cloudwatch get-metric-statistics`
3. Confirm SNS subscription is confirmed
4. Review alarm configuration (threshold, evaluation periods)

### Missing Logs

1. Verify log group exists
2. Check task role has CloudWatch Logs permissions
3. Confirm log configuration in task definition
4. Check retention settings haven't deleted logs

## Next Steps

- Set up Grafana for advanced visualization
- Implement Prometheus for metrics aggregation
- Add APM tool (Datadog, New Relic, etc.)
- Create runbooks for common alerts
- Set up log forwarding to SIEM
- Implement synthetic monitoring

## Resources

- [CloudWatch Container Insights](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/ContainerInsights.html)
- [CloudWatch Logs Insights Query Syntax](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/CWL_QuerySyntax.html)
- [AWS X-Ray Documentation](https://docs.aws.amazon.com/xray/)
- [ECS CloudWatch Metrics](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/cloudwatch-metrics.html)
