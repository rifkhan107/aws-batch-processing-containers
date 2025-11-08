# ECS Auto-Scaling Batch Processing with SQS

This example demonstrates event-driven batch processing with automatic scaling based on SQS queue depth.

## Architecture

```
Message Producer → SQS Queue → ECS Service (Auto-scaling) → S3 Results
                       ↓              ↓
                      DLQ     CloudWatch Metrics
                                     ↓
                            Application Auto Scaling
```

## Use Cases

- Image/video processing pipelines
- Data transformation and ETL
- Batch notifications/email sending
- File processing from S3 uploads
- Web scraping jobs
- ML inference batching

## Key Features

- **Auto-scaling**: Tasks scale up/down based on queue depth
- **Dead Letter Queue**: Failed messages are sent to DLQ for investigation
- **Long Polling**: Reduces empty receives and costs
- **Graceful Shutdown**: Tasks process messages until queue is empty
- **Cost-Effective**: Pay only for what you process

## Components

- **SQS Queue**: Holds batch job messages
- **ECS Service**: Processes messages with auto-scaling
- **Application Auto Scaling**: Scales tasks based on backlog per instance metric
- **Dead Letter Queue**: Captures failed messages after 3 retries
- **Lambda Producer**: Sample function to generate test messages
- **S3 Bucket**: Stores processing results
- **CloudWatch**: Monitoring and alarms

## How Auto-Scaling Works

The service uses **Target Tracking Scaling** with a custom metric:

```
Backlog Per Instance = Queue Size / Running Task Count
```

**Example**:
- Queue has 50 messages
- Target is 5 messages per task
- Auto-scaling will scale to: 50 / 5 = 10 tasks

**Scaling behavior**:
- Scale-out: Fast (60 seconds cooldown)
- Scale-in: Slower (300 seconds cooldown) to avoid flapping

## Deployment

### 1. Build and Push Docker Image

```bash
cd docker

# Get ECR repository URL (after terraform apply)
ECR_URL=$(cd ../terraform && terraform output -raw ecr_repository_url)

# Authenticate to ECR
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin $ECR_URL

# Build and push
docker build -t ecs-sqs-processor .
docker tag ecs-sqs-processor:latest $ECR_URL:latest
docker push $ECR_URL:latest
```

### 2. Deploy Infrastructure

```bash
cd terraform

terraform init
terraform plan
terraform apply
```

### 3. Test the System

#### Send Test Messages

```bash
# Get Lambda function name
LAMBDA_NAME=$(terraform output -raw lambda_function_name)

# Send 20 messages to queue
aws lambda invoke \
  --function-name $LAMBDA_NAME \
  --payload '{"num_messages": 20}' \
  response.json

cat response.json
```

#### Monitor Auto-Scaling

```bash
# Watch ECS service scale
watch -n 5 "aws ecs describe-services \
  --cluster $(terraform output -raw ecs_cluster_name) \
  --services $(terraform output -raw ecs_service_name) \
  --query 'services[0].[desiredCount,runningCount]' \
  --output text"
```

#### Check Queue Metrics

```bash
# Get queue URL
QUEUE_URL=$(terraform output -raw sqs_queue_url)

# Check queue depth
aws sqs get-queue-attributes \
  --queue-url $QUEUE_URL \
  --attribute-names ApproximateNumberOfMessages \
  --query 'Attributes.ApproximateNumberOfMessages'
```

#### View Task Logs

```bash
# Tail CloudWatch logs
aws logs tail /ecs/ecs-sqs-batch-sqs-processor --follow
```

## Configuration

### Auto-Scaling Parameters

Edit in `variables.tf`:

```hcl
min_tasks = 1   # Minimum tasks always running
max_tasks = 10  # Maximum tasks during peak load

# Target messages per task
# Lower value = more aggressive scaling
# Higher value = fewer tasks, more messages per task
target_messages_per_task = 5
```

### Task Configuration

```hcl
task_cpu    = "256"  # Adjust based on workload
task_memory = "512"

# For CPU-intensive work:
# task_cpu = "1024", task_memory = "2048"
```

### SQS Configuration

In `main.tf`:

```hcl
visibility_timeout_seconds = 300  # Time task has to process message
message_retention_seconds  = 86400  # How long messages are kept
receive_wait_time_seconds  = 20     # Long polling duration

# DLQ configuration
maxReceiveCount = 3  # Retries before sending to DLQ
```

## Monitoring

### CloudWatch Metrics

Key metrics to monitor:

1. **SQS Metrics**:
   - `ApproximateNumberOfMessagesVisible`: Messages waiting
   - `ApproximateAgeOfOldestMessage`: Queue latency
   - `NumberOfMessagesSent`: Incoming rate
   - `NumberOfMessagesDeleted`: Processing rate

2. **ECS Metrics**:
   - `RunningTaskCount`: Current tasks
   - `CPUUtilization`: Task CPU usage
   - `MemoryUtilization`: Task memory usage

3. **Custom Application Metrics**:
   - Messages processed per task
   - Processing time per message
   - Success/failure rates

### Create CloudWatch Dashboard

```bash
aws cloudwatch put-dashboard \
  --dashboard-name ecs-sqs-batch \
  --dashboard-body file://dashboard.json
```

### Alarms

**DLQ Alarm** (automatically created):
```bash
# Check DLQ alarm status
aws cloudwatch describe-alarms \
  --alarm-names ecs-sqs-batch-dlq-messages
```

**Additional recommended alarms**:

```bash
# Alarm for old messages
aws cloudwatch put-metric-alarm \
  --alarm-name sqs-message-age \
  --metric-name ApproximateAgeOfOldestMessage \
  --namespace AWS/SQS \
  --statistic Maximum \
  --period 300 \
  --evaluation-periods 2 \
  --threshold 1800 \
  --comparison-operator GreaterThanThreshold \
  --dimensions Name=QueueName,Value=ecs-sqs-batch-batch-queue
```

## Processing Results

Results are stored in S3:

```bash
# List processed results
aws s3 ls s3://$(terraform output -raw s3_bucket_name)/results/ --recursive

# Download a result
aws s3 cp s3://$(terraform output -raw s3_bucket_name)/results/2024/01/15/job-id.json .
```

## Dead Letter Queue

Check failed messages:

```bash
# Get DLQ URL
DLQ_URL=$(terraform output -raw sqs_dlq_url)

# Receive messages from DLQ
aws sqs receive-message \
  --queue-url $DLQ_URL \
  --max-number-of-messages 10

# After investigating, purge DLQ
aws sqs purge-queue --queue-url $DLQ_URL
```

## Load Testing

### Generate High Load

```bash
# Send 100 messages
for i in {1..10}; do
  aws lambda invoke \
    --function-name $LAMBDA_NAME \
    --payload '{"num_messages": 10}' \
    --cli-binary-format raw-in-base64-out \
    response-$i.json &
done
wait

# Watch the service scale up
```

### Expected Behavior

- Messages: 100
- Target per task: 5
- Expected tasks: 100/5 = 20, capped at max_tasks (10)
- Scale-out time: ~2-3 minutes
- Processing time: ~5-10 minutes
- Scale-in time: ~5 minutes after queue empty

## Cost Estimation

**Monthly costs for moderate usage** (1000 jobs/day):

- **ECS Fargate**:
  - Average 2 tasks × 10 min/day × $0.04/vCPU-hr = ~$0.50
  - Memory: ~$0.05
- **SQS**:
  - 1000 messages/day × 30 = 30,000 requests/month
  - First 1M free, then $0.40/million = ~$0.01
- **S3**: ~$0.50/month (storage + requests)
- **CloudWatch Logs**: ~$2/month
- **Lambda**: Within free tier

**Total: ~$3-5/month** for 30,000 jobs

**High volume** (10,000 jobs/day):
- ECS: ~$15-20
- SQS: ~$0.10
- S3: ~$2
- CloudWatch: ~$5

**Total: ~$20-30/month** for 300,000 jobs

## Optimization Tips

### 1. Batch Processing
Process multiple messages per task invocation:
```python
# Increase MAX_MESSAGES in environment
MAX_MESSAGES = 50  # Process up to 50 messages per task
```

### 2. Use Fargate Spot
Save up to 70% on compute:
```hcl
capacity_provider_strategy {
  capacity_provider = "FARGATE_SPOT"
  weight            = 1
}
```

### 3. Optimize Container Size
Right-size CPU and memory:
```bash
# Monitor actual usage
aws ecs describe-tasks --tasks <task-arn> \
  --query 'tasks[0].containers[0].{CPU:cpu,Memory:memory}'
```

### 4. Tune Auto-Scaling
- **Aggressive scaling**: Lower target (e.g., 3 messages/task)
- **Conservative scaling**: Higher target (e.g., 10 messages/task)
- Adjust cooldown periods based on processing time

## Troubleshooting

### Tasks Not Scaling

1. Check CloudWatch metrics for queue depth
2. Verify auto-scaling policy is active
3. Check if hitting max_tasks limit
4. Review IAM permissions for auto-scaling

### Messages Going to DLQ

1. Check CloudWatch Logs for errors
2. Review message format
3. Increase visibility timeout if processing takes longer
4. Fix application bugs

### High Costs

1. Check if tasks are scaling down properly
2. Verify min_tasks isn't too high
3. Consider Fargate Spot
4. Optimize task resource allocation

## Best Practices

1. **Idempotency**: Design jobs to be safely re-runnable
2. **Visibility Timeout**: Set to 6× your average processing time
3. **DLQ Monitoring**: Set up alerts for DLQ messages
4. **Message Attributes**: Use for filtering and routing
5. **Batch Deletion**: Delete messages immediately after processing
6. **Graceful Shutdown**: Handle SIGTERM to finish processing
7. **Circuit Breakers**: Stop processing if downstream services fail
8. **Structured Logging**: Log job_id, status, duration for debugging

## Advanced Features

### Priority Queues

Create separate queues for different priorities:
```hcl
resource "aws_sqs_queue" "high_priority" {
  name = "high-priority-queue"
}

# Deploy separate ECS services for each priority
```

### FIFO Queue

For ordered processing:
```hcl
resource "aws_sqs_queue" "batch_queue_fifo" {
  name                        = "batch-queue.fifo"
  fifo_queue                  = true
  content_based_deduplication = true
}
```

### S3 Event Integration

Trigger processing on file uploads:
```hcl
resource "aws_s3_bucket_notification" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  queue {
    queue_arn = aws_sqs_queue.batch_queue.arn
    events    = ["s3:ObjectCreated:*"]
  }
}
```

## Cleanup

```bash
cd terraform
terraform destroy
```

## Next Steps

- Add X-Ray tracing for distributed tracing
- Implement Step Functions for complex workflows
- Add API Gateway for on-demand job submission
- Use EventBridge for event routing
- Implement custom CloudWatch metrics
- Add Cost and Usage Reports integration
