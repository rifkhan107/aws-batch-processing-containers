# Deployment Guide - AWS Batch Processing with Containers

Complete deployment guide for all three batch processing patterns.

## Prerequisites

- AWS Account with appropriate permissions
- AWS CLI configured (`aws configure`)
- Docker installed
- Terraform >= 1.0 installed
- kubectl installed (for EKS examples)
- eksctl installed (for EKS cluster creation)

## Quick Start

Choose your deployment path based on your use case:

### Option 1: Simple Scheduled Tasks → ECS with EventBridge

Best for: Daily reports, periodic cleanup, simple cron jobs

### Option 2: Event-Driven Auto-Scaling → ECS with SQS

Best for: Variable workloads, image/video processing, data pipelines

### Option 3: Advanced Scheduling → EKS with Jobs/CronJobs

Best for: Complex workflows, existing Kubernetes infrastructure, parallel processing

## Deployment Path 1: ECS Scheduled Tasks

**Time to deploy**: ~15 minutes

### Step 1: Deploy Infrastructure

```bash
cd ecs-scheduled/terraform

terraform init
terraform plan -var="notification_email=your-email@example.com"
terraform apply -var="notification_email=your-email@example.com"

# Note the ECR repository URL from output
ECR_URL=$(terraform output -raw ecr_repository_url)
```

### Step 2: Build and Push Docker Image

```bash
cd ../docker

# Authenticate to ECR
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin $ECR_URL

# Build and push
docker build -t ecs-scheduled-batch .
docker tag ecs-scheduled-batch:latest $ECR_URL:latest
docker push $ECR_URL:latest
```

### Step 3: Confirm SNS Subscription

Check your email and confirm the SNS subscription.

### Step 4: Test

```bash
cd ../terraform

# Manually trigger the task
TASK_DEF=$(terraform output -raw task_definition_arn)
CLUSTER=$(terraform output -raw ecs_cluster_name)
SUBNET=$(aws ec2 describe-subnets --filters "Name=default-for-az,Values=true" --query 'Subnets[0].SubnetId' --output text)
SG=$(aws ec2 describe-security-groups --filters "Name=group-name,Values=ecs-scheduled-batch-ecs-tasks-sg" --query 'SecurityGroups[0].GroupId' --output text)

aws ecs run-task \
  --cluster $CLUSTER \
  --task-definition $TASK_DEF \
  --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[$SUBNET],securityGroups=[$SG],assignPublicIp=ENABLED}"

# Check logs
aws logs tail /ecs/ecs-scheduled-batch-scheduled-batch --follow
```

---

## Deployment Path 2: ECS with SQS Auto-Scaling

**Time to deploy**: ~20 minutes

### Step 1: Deploy Infrastructure

```bash
cd ecs-sqs-autoscaling/terraform

terraform init
terraform plan
terraform apply

# Save outputs
ECR_URL=$(terraform output -raw ecr_repository_url)
QUEUE_URL=$(terraform output -raw sqs_queue_url)
LAMBDA_NAME=$(terraform output -raw lambda_function_name)
```

### Step 2: Build and Push Docker Image

```bash
cd ../docker

aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin $ECR_URL

docker build -t ecs-sqs-processor .
docker tag ecs-sqs-processor:latest $ECR_URL:latest
docker push $ECR_URL:latest
```

### Step 3: Update ECS Service

After pushing the image, force a new deployment:

```bash
CLUSTER=$(cd ../terraform && terraform output -raw ecs_cluster_name)
SERVICE=$(cd ../terraform && terraform output -raw ecs_service_name)

aws ecs update-service \
  --cluster $CLUSTER \
  --service $SERVICE \
  --force-new-deployment
```

### Step 4: Test Auto-Scaling

```bash
# Send test messages
aws lambda invoke \
  --function-name $LAMBDA_NAME \
  --payload '{"num_messages": 50}' \
  response.json

cat response.json

# Watch service scale
watch -n 5 "aws ecs describe-services \
  --cluster $CLUSTER \
  --services $SERVICE \
  --query 'services[0].[desiredCount,runningCount]' \
  --output text"

# Check queue depth
aws sqs get-queue-attributes \
  --queue-url $QUEUE_URL \
  --attribute-names ApproximateNumberOfMessagesVisible

# View logs
aws logs tail /ecs/ecs-sqs-batch-sqs-processor --follow
```

### Step 5: Check Results in S3

```bash
S3_BUCKET=$(cd ../terraform && terraform output -raw s3_bucket_name)
aws s3 ls s3://$S3_BUCKET/results/ --recursive
```

---

## Deployment Path 3: EKS Jobs and CronJobs

**Time to deploy**: ~45 minutes (including cluster creation)

### Step 1: Create EKS Cluster (if needed)

```bash
# Create cluster
eksctl create cluster \
  --name batch-processing-cluster \
  --region us-east-1 \
  --nodegroup-name standard-workers \
  --node-type t3.medium \
  --nodes 2 \
  --nodes-min 1 \
  --nodes-max 4 \
  --managed

# This takes ~15-20 minutes

# Configure kubectl
aws eks update-kubeconfig --region us-east-1 --name batch-processing-cluster

# Verify
kubectl get nodes
```

### Step 2: Enable OIDC Provider

```bash
eksctl utils associate-iam-oidc-provider \
  --region us-east-1 \
  --cluster batch-processing-cluster \
  --approve
```

### Step 3: Deploy Infrastructure

```bash
cd eks-jobs/terraform

terraform init
terraform plan -var="eks_cluster_name=batch-processing-cluster"
terraform apply -var="eks_cluster_name=batch-processing-cluster"

ECR_URL=$(terraform output -raw ecr_repository_url)
```

### Step 4: Build and Push Docker Image

```bash
cd ../docker

aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin $ECR_URL

docker build -t eks-batch-processor .
docker tag eks-batch-processor:latest $ECR_URL:latest
docker push $ECR_URL:latest
```

### Step 5: Update and Apply Kubernetes Manifests

```bash
cd ../k8s-manifests

# Get your account details
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGION=us-east-1

# Update manifests
sed -i "s/<ACCOUNT_ID>/$ACCOUNT_ID/g" *.yaml
sed -i "s/<REGION>/$REGION/g" *.yaml

# Apply manifests
kubectl apply -f job.yaml
kubectl apply -f cronjob.yaml
```

### Step 6: Test Jobs

```bash
# Check jobs
kubectl get jobs
kubectl get cronjobs

# View a job's logs
kubectl logs job/batch-processing-job

# Manually trigger a CronJob
kubectl create job --from=cronjob/daily-report-job manual-test-1

# Check results in S3
S3_BUCKET=$(cd ../terraform && terraform output -raw s3_bucket_name)
aws s3 ls s3://$S3_BUCKET/results/ --recursive
```

---

## Monitoring Setup (All Patterns)

### Deploy CloudWatch Dashboard

```bash
cd monitoring/cloudwatch-dashboards

aws cloudwatch put-dashboard \
  --dashboard-name batch-processing-dashboard \
  --dashboard-body file://batch-monitoring-dashboard.json

# View dashboard URL
echo "https://console.aws.amazon.com/cloudwatch/home?region=us-east-1#dashboards:name=batch-processing-dashboard"
```

### Deploy CloudWatch Alarms (for SQS pattern)

```bash
cd monitoring/alarms

terraform init
terraform apply \
  -var="queue_name=ecs-sqs-batch-batch-queue" \
  -var="dlq_name=ecs-sqs-batch-batch-dlq" \
  -var="ecs_cluster_name=ecs-sqs-batch-cluster" \
  -var="ecs_service_name=ecs-sqs-batch-processor-service" \
  -var="log_group_name=/ecs/ecs-sqs-batch-sqs-processor" \
  -var="alarm_email=your-email@example.com"
```

---

## Common Issues and Solutions

### Issue: "AccessDeniedException" when pushing to ECR

**Solution**: Authenticate to ECR:

```bash
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin <account-id>.dkr.ecr.us-east-1.amazonaws.com
```

### Issue: ECS tasks not starting

**Possible causes**:

1. Image not found in ECR → Verify image was pushed
2. IAM role issues → Check task execution role permissions
3. No capacity → Check VPC has available IPs

**Debug**:

```bash
# Check task status
aws ecs describe-tasks \
  --cluster <cluster-name> \
  --tasks <task-arn>

# Check stopped tasks
aws ecs list-tasks \
  --cluster <cluster-name> \
  --desired-status STOPPED
```

### Issue: Kubectl can't connect to cluster

**Solution**:

```bash
# Update kubeconfig
aws eks update-kubeconfig --region us-east-1 --name batch-processing-cluster

# Verify
kubectl cluster-info
```

### Issue: SQS messages not being processed

**Checklist**:

1. ✓ ECS service is running: `aws ecs describe-services`
2. ✓ Tasks are healthy: `aws ecs list-tasks`
3. ✓ IAM role has SQS permissions
4. ✓ Queue URL is correct in task definition
5. ✓ Check CloudWatch Logs for errors

### Issue: High costs

**Solutions**:

1. Use Fargate Spot (70% savings):

   ```hcl
   capacity_provider_strategy {
     capacity_provider = "FARGATE_SPOT"
     weight           = 1
   }
   ```

2. Right-size resources:

   ```bash
   # Monitor actual usage
   aws ecs describe-tasks --tasks <task-arn> \
     --query 'tasks[0].containers[0].{CPU:cpu,Memory:memory}'
   ```

3. Set appropriate retention:

   ```hcl
   retention_in_days = 7  # Instead of unlimited
   ```

4. Clean up resources:
   ```bash
   # Delete old task definitions
   # Purge SQS queues when not in use
   # Delete unused ECR images
   ```

---

## Production Checklist

Before going to production, ensure:

### Security

- [ ] Enable encryption at rest (S3, SQS, ECR)
- [ ] Enable encryption in transit (HTTPS, VPC endpoints)
- [ ] Use IRSA/task roles (not access keys)
- [ ] Scan container images (ECR scan on push)
- [ ] Enable VPC Flow Logs
- [ ] Use Secrets Manager for credentials
- [ ] Enable CloudTrail logging
- [ ] Implement least-privilege IAM policies

### Monitoring

- [ ] CloudWatch Logs retention configured
- [ ] Alarms set up for critical metrics
- [ ] SNS notifications configured
- [ ] Dashboard created
- [ ] Container Insights enabled
- [ ] DLQ monitoring in place

### Reliability

- [ ] Dead Letter Queue configured
- [ ] Retry logic implemented
- [ ] Idempotency ensured
- [ ] Timeouts configured
- [ ] Auto-scaling tested
- [ ] Disaster recovery plan documented

### Cost Optimization

- [ ] Right-sized task resources
- [ ] Fargate Spot considered
- [ ] Log retention optimized
- [ ] Auto-scaling tuned
- [ ] Cost anomaly detection enabled
- [ ] Tags applied for cost allocation

### Operations

- [ ] Runbooks created for common issues
- [ ] On-call rotation defined
- [ ] Deployment pipeline automated
- [ ] Rollback procedure tested
- [ ] Documentation up to date

---

## Cleanup

### Remove ECS Scheduled Resources

```bash
cd ecs-scheduled/terraform
terraform destroy -var="notification_email=your-email@example.com"
```

### Remove ECS SQS Resources

```bash
cd ecs-sqs-autoscaling/terraform
terraform destroy
```

### Remove EKS Resources

```bash
# Delete Kubernetes resources
cd eks-jobs/k8s-manifests
kubectl delete -f .

# Destroy Terraform resources
cd ../terraform
terraform destroy -var="eks_cluster_name=batch-processing-cluster"

# Delete EKS cluster
eksctl delete cluster --name batch-processing-cluster
```

### Remove Monitoring Resources

```bash
# Delete dashboard
aws cloudwatch delete-dashboards --dashboard-names batch-processing-dashboard

# Destroy alarms
cd monitoring/alarms
terraform destroy
```

---

## Next Steps

After successful deployment:

1. **Customize for your use case**:

   - Modify Docker applications
   - Adjust resource allocations
   - Tune auto-scaling parameters

2. **Add advanced features**:

   - Implement Step Functions for workflows
   - Add API Gateway for on-demand triggering
   - Integrate with EventBridge for event routing

3. **Enhance monitoring**:

   - Add Grafana dashboards
   - Implement distributed tracing with X-Ray
   - Set up log aggregation with OpenSearch

4. **Optimize costs**:
   - Analyze usage patterns
   - Implement Savings Plans
   - Use Reserved Capacity where applicable

## Support and Resources

- **Project Issues**: [GitHub Issues](https://github.com/your-repo/issues)
- **AWS Documentation**: [ECS](https://docs.aws.amazon.com/ecs/) | [EKS](https://docs.aws.amazon.com/eks/)
- **Community**: AWS Community Builders, AWS Forums

## License

MIT License - See LICENSE file for details
