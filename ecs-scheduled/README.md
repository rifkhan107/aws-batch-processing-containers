# ECS Scheduled Batch Processing with EventBridge

This example demonstrates how to run scheduled batch jobs on ECS Fargate using Amazon EventBridge (CloudWatch Events).

## Architecture

```
EventBridge Rule (Cron) → ECS Fargate Task → S3 (Reports) + SNS (Notifications)
                              ↓
                        CloudWatch Logs
```

## Use Cases

- Daily/Weekly/Monthly report generation
- Scheduled data exports
- Periodic cleanup tasks
- Batch data synchronization
- Scheduled ETL jobs

## Components

- **ECS Cluster**: Runs the batch tasks on Fargate
- **EventBridge Rule**: Triggers tasks on a cron schedule
- **S3 Bucket**: Stores generated reports
- **SNS Topic**: Sends success/failure notifications
- **CloudWatch Logs**: Captures task logs

## Prerequisites

- AWS CLI configured with appropriate credentials
- Docker installed
- Terraform >= 1.0

## Deployment Steps

### 1. Build and Push Docker Image

```bash
cd docker

# Authenticate to ECR (run this after terraform apply to get the repository URL)
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin <account-id>.dkr.ecr.us-east-1.amazonaws.com

# Build the image
docker build -t ecs-scheduled-batch .

# Tag the image
docker tag ecs-scheduled-batch:latest <ecr-repository-url>:latest

# Push to ECR
docker push <ecr-repository-url>:latest
```

### 2. Deploy Infrastructure

```bash
cd terraform

# Initialize Terraform
terraform init

# Review the plan
terraform plan -var="notification_email=your-email@example.com"

# Apply the configuration
terraform apply -var="notification_email=your-email@example.com"
```

### 3. Confirm SNS Subscription

After deployment, check your email and confirm the SNS subscription to receive notifications.

### 4. Test the Setup

You can manually trigger the task to test:

```bash
# Get the task definition ARN from terraform output
TASK_DEF_ARN=$(terraform output -raw task_definition_arn)
CLUSTER_NAME=$(terraform output -raw ecs_cluster_name)

# Get subnet and security group
SUBNET_ID=$(aws ec2 describe-subnets --filters "Name=default-for-az,Values=true" --query 'Subnets[0].SubnetId' --output text)
SG_ID=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=ecs-scheduled-batch-ecs-tasks-sg" --query 'SecurityGroups[0].GroupId' --output text)

# Run the task manually
aws ecs run-task \
  --cluster $CLUSTER_NAME \
  --task-definition $TASK_DEF_ARN \
  --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[$SUBNET_ID],securityGroups=[$SG_ID],assignPublicIp=ENABLED}"
```

## Configuration

### Schedule Expressions

The default schedule is daily at 2 AM UTC. You can customize this in `variables.tf`:

```hcl
# Cron expression format: cron(Minutes Hours Day-of-month Month Day-of-week Year)
# Examples:
schedule_expression = "cron(0 2 * * ? *)"    # Daily at 2 AM UTC
schedule_expression = "cron(0 */6 * * ? *)"  # Every 6 hours
schedule_expression = "cron(0 9 ? * MON *)"  # Every Monday at 9 AM UTC

# Rate expression format:
schedule_expression = "rate(1 day)"   # Every day
schedule_expression = "rate(4 hours)" # Every 4 hours
```

### Task Resources

Adjust CPU and memory in `variables.tf`:

```hcl
task_cpu    = "256"  # .25 vCPU
task_memory = "512"  # 512 MB

# Valid combinations:
# CPU: 256 (.25 vCPU), Memory: 512, 1024, 2048
# CPU: 512 (.5 vCPU), Memory: 1024-4096 (in 1GB increments)
# CPU: 1024 (1 vCPU), Memory: 2048-8192 (in 1GB increments)
```

## Monitoring

### CloudWatch Logs

View task logs:
```bash
aws logs tail /ecs/ecs-scheduled-batch-scheduled-batch --follow
```

### Container Insights

The cluster has Container Insights enabled. View metrics in the CloudWatch console:
- Navigate to CloudWatch → Container Insights
- Select your ECS cluster
- View task-level metrics (CPU, memory, network)

### CloudWatch Alarms

You can add alarms for failed tasks:

```bash
aws cloudwatch put-metric-alarm \
  --alarm-name ecs-batch-task-failed \
  --alarm-description "Alert when ECS batch task fails" \
  --metric-name TasksFailed \
  --namespace ECS/ContainerInsights \
  --statistic Sum \
  --period 300 \
  --evaluation-periods 1 \
  --threshold 1 \
  --comparison-operator GreaterThanThreshold \
  --dimensions Name=ClusterName,Value=ecs-scheduled-batch-batch-cluster
```

## Cost Estimation

Approximate monthly costs for running this setup:

**Daily execution (5-minute task runtime):**
- ECS Fargate: 30 tasks × 5 min × $0.04/vCPU-hour × 0.25 vCPU = ~$0.25
- ECS Fargate Memory: 30 tasks × 5 min × $0.004/GB-hour × 0.5 GB = ~$0.01
- S3 Storage: ~$0.02/month (assuming small reports)
- Data Transfer: Minimal
- CloudWatch Logs: ~$0.50/month (7-day retention)

**Total: ~$1-2/month**

## Cleanup

To destroy all resources:

```bash
cd terraform
terraform destroy -var="notification_email=your-email@example.com"
```

## Troubleshooting

### Task fails to start

1. Check CloudWatch Logs for error messages
2. Verify IAM roles have correct permissions
3. Ensure ECR image is successfully pushed
4. Check security group allows outbound internet access

### No SNS notifications

1. Confirm SNS subscription in email
2. Verify SNS_TOPIC_ARN environment variable is set in task definition
3. Check IAM task role has SNS publish permissions

### S3 upload fails

1. Verify S3 bucket exists
2. Check IAM task role has S3 PutObject permissions
3. Ensure bucket name is correctly set in environment variables

## Best Practices

1. **Idempotency**: Ensure your batch job can be safely re-run
2. **Error Handling**: Implement proper exception handling and logging
3. **Timeouts**: Set appropriate task timeouts to prevent runaway jobs
4. **Resource Limits**: Right-size CPU and memory to avoid waste
5. **Security**: Use least-privilege IAM policies, scan container images
6. **Monitoring**: Set up CloudWatch alarms for failures
7. **Cost Optimization**: Use Fargate Spot for non-critical workloads

## Next Steps

- Add Dead Letter Queue (DLQ) for failed tasks
- Implement retry logic with exponential backoff
- Add CloudWatch Dashboard for monitoring
- Configure auto-scaling for variable workloads
- Integrate with AWS Step Functions for complex workflows
