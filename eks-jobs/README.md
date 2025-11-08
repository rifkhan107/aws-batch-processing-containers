# EKS Batch Processing with Kubernetes Jobs and CronJobs

This example demonstrates batch processing on Amazon EKS using Kubernetes Jobs and CronJobs.

## Architecture

```
EventBridge/Manual → Kubernetes Job → Pod(s) → S3 Results
                          ↓
                    CloudWatch Logs

CronJob Schedule → Kubernetes CronJob → Job → Pod(s) → S3 Results
```

## Use Cases

- **Jobs** (one-time execution):
  - On-demand data processing
  - Manual ETL runs
  - Database migrations
  - One-time analytics
  - Event-triggered processing

- **CronJobs** (scheduled execution):
  - Daily/weekly/monthly reports
  - Scheduled backups
  - Data cleanup
  - Model training/retraining
  - Periodic data synchronization

## Components

- **Kubernetes Jobs**: Run containers to completion (one-time or parallel)
- **Kubernetes CronJobs**: Schedule Jobs to run at specific times
- **Service Account with IRSA**: Provides AWS IAM permissions to pods
- **ECR**: Container image registry
- **S3**: Storage for batch results
- **CloudWatch**: Logging and monitoring

## Prerequisites

- Existing EKS cluster (or create one with eksctl)
- kubectl configured
- AWS CLI configured
- Docker installed
- Terraform >= 1.0

## Setup

### 1. Create EKS Cluster (if needed)

```bash
# Install eksctl if not already installed
# https://eksctl.io/installation/

# Create a basic EKS cluster
eksctl create cluster \
  --name batch-processing-cluster \
  --region us-east-1 \
  --nodegroup-name standard-workers \
  --node-type t3.medium \
  --nodes 2 \
  --nodes-min 1 \
  --nodes-max 4 \
  --managed

# Configure kubectl
aws eks update-kubeconfig --region us-east-1 --name batch-processing-cluster
```

### 2. Enable OIDC Provider (for IRSA)

```bash
# Check if OIDC provider exists
eksctl utils associate-iam-oidc-provider \
  --region us-east-1 \
  --cluster batch-processing-cluster \
  --approve
```

### 3. Build and Push Docker Image

```bash
cd docker

# Build the image
docker build -t eks-batch-processor .

# Tag and push to ECR (get URL from terraform output)
ECR_URL=$(cd ../terraform && terraform output -raw ecr_repository_url)

aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin $ECR_URL

docker tag eks-batch-processor:latest $ECR_URL:latest
docker push $ECR_URL:latest
```

### 4. Deploy with Terraform

```bash
cd terraform

terraform init

# Deploy (specify your EKS cluster name)
terraform apply -var="eks_cluster_name=batch-processing-cluster"
```

### 5. Update Kubernetes Manifests

Update the image URLs in the manifests:

```bash
cd ../k8s-manifests

# Get your account ID and region
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGION=us-east-1

# Update manifests (replace placeholders)
sed -i "s/<ACCOUNT_ID>/$ACCOUNT_ID/g" *.yaml
sed -i "s/<REGION>/$REGION/g" *.yaml
```

## Usage

### Running One-Time Jobs

```bash
# Apply the job manifest
kubectl apply -f k8s-manifests/job.yaml

# Watch job status
kubectl get jobs -w

# View job logs
kubectl logs job/batch-processing-job

# Check pod status
kubectl get pods -l app=batch-processor

# Describe job for details
kubectl describe job batch-processing-job

# Delete completed job
kubectl delete job batch-processing-job
```

### Running Parallel Jobs

```bash
# The parallel job manifest creates 10 completions with 3 parallel pods
kubectl apply -f k8s-manifests/job.yaml

# Watch progress
kubectl get jobs parallel-batch-job -w

# See all pods
kubectl get pods -l job-type=parallel
```

### Deploying CronJobs

```bash
# Apply CronJob manifests
kubectl apply -f k8s-manifests/cronjob.yaml

# List all CronJobs
kubectl get cronjobs

# Describe a CronJob
kubectl describe cronjob daily-report-job

# View CronJob schedule and last execution
kubectl get cronjob daily-report-job -o yaml | grep -A5 "schedule"

# Manually trigger a CronJob (create a Job from CronJob)
kubectl create job --from=cronjob/daily-report-job manual-run-1

# View jobs created by CronJob
kubectl get jobs -l app=batch-processor
```

### Managing CronJobs

```bash
# Suspend a CronJob (stop scheduling new jobs)
kubectl patch cronjob daily-report-job -p '{"spec":{"suspend":true}}'

# Resume a CronJob
kubectl patch cronjob daily-report-job -p '{"spec":{"suspend":false}}'

# Update CronJob schedule
kubectl patch cronjob daily-report-job -p '{"spec":{"schedule":"0 3 * * *"}}'

# Delete a CronJob
kubectl delete cronjob daily-report-job
```

## Cron Schedule Examples

```yaml
# Every minute
schedule: "*/1 * * * *"

# Every 15 minutes
schedule: "*/15 * * * *"

# Every hour
schedule: "0 * * * *"

# Every day at 2 AM UTC
schedule: "0 2 * * *"

# Every day at 6 AM and 6 PM
schedule: "0 6,18 * * *"

# Every Monday at 9 AM
schedule: "0 9 * * 1"

# First day of every month at midnight
schedule: "0 0 1 * *"

# Every weekday at 5 PM
schedule: "0 17 * * 1-5"
```

## Monitoring

### View Logs

```bash
# Logs from a specific job
kubectl logs job/batch-processing-job

# Logs from all pods in a job
kubectl logs -l job-name=batch-processing-job

# Follow logs in real-time
kubectl logs -f job/batch-processing-job

# Logs from previous run
kubectl logs job/batch-processing-job --previous

# Logs with timestamps
kubectl logs job/batch-processing-job --timestamps
```

### Job Status

```bash
# Get job status
kubectl get jobs

# Watch for job completion
kubectl wait --for=condition=complete --timeout=600s job/batch-processing-job

# Check for failures
kubectl get jobs -o json | jq '.items[] | select(.status.failed > 0)'

# Get job events
kubectl get events --field-selector involvedObject.name=batch-processing-job
```

### CloudWatch Container Insights

Enable Container Insights for advanced monitoring:

```bash
# Deploy CloudWatch agent
kubectl apply -f https://raw.githubusercontent.com/aws-samples/amazon-cloudwatch-container-insights/latest/k8s-deployment-manifest-templates/deployment-mode/daemonset/container-insights-monitoring/quickstart/cwagent-fluentd-quickstart.yaml

# View metrics in CloudWatch Console
# Navigate to: CloudWatch → Container Insights → Performance monitoring
```

### Prometheus Metrics (Optional)

```bash
# Install kube-state-metrics for job metrics
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm install kube-state-metrics prometheus-community/kube-state-metrics

# Example queries:
# - kube_job_status_succeeded
# - kube_job_status_failed
# - kube_cronjob_next_schedule_time
```

## Checking Results

```bash
# List results in S3
S3_BUCKET=$(cd terraform && terraform output -raw s3_bucket_name)
aws s3 ls s3://$S3_BUCKET/results/ --recursive

# Download a result
aws s3 cp s3://$S3_BUCKET/results/report-generation/2024/01/15/job-xyz.json .

# View result
cat job-xyz.json | jq
```

## Advanced Features

### Parallel Processing with Indexed Jobs

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: indexed-job
spec:
  completions: 10
  parallelism: 3
  completionMode: Indexed  # Each pod gets a unique index

  template:
    spec:
      containers:
        - name: processor
          env:
            - name: JOB_COMPLETION_INDEX
              valueFrom:
                fieldRef:
                  fieldPath: metadata.annotations['batch.kubernetes.io/job-completion-index']
```

### Job with Volume Mounts

```yaml
spec:
  template:
    spec:
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: batch-data-pvc

      containers:
        - name: processor
          volumeMounts:
            - name: data
              mountPath: /data
```

### Job with Init Containers

```yaml
spec:
  template:
    spec:
      initContainers:
        - name: setup
          image: busybox
          command: ['sh', '-c', 'echo "Setup complete"']

      containers:
        - name: processor
          # main container
```

### Job with Resource Limits

```yaml
resources:
  requests:
    cpu: "1000m"
    memory: "2Gi"
    ephemeral-storage: "10Gi"
  limits:
    cpu: "2000m"
    memory: "4Gi"
    ephemeral-storage: "20Gi"
```

### Job with Node Affinity

```yaml
spec:
  template:
    spec:
      affinity:
        nodeAffinity:
          requiredDuringSchedulingIgnoredDuringExecution:
            nodeSelectorTerms:
              - matchExpressions:
                  - key: node.kubernetes.io/instance-type
                    operator: In
                    values:
                      - c5.xlarge
                      - c5.2xlarge
```

## Cost Optimization

### 1. Use Spot Instances

```bash
# Create node group with Spot instances
eksctl create nodegroup \
  --cluster batch-processing-cluster \
  --name batch-spot-workers \
  --node-type c5.large \
  --nodes 0 \
  --nodes-min 0 \
  --nodes-max 10 \
  --spot
```

Use node affinity to target spot nodes:

```yaml
spec:
  template:
    spec:
      affinity:
        nodeAffinity:
          preferredDuringSchedulingIgnoredDuringExecution:
            - weight: 100
              preference:
                matchExpressions:
                  - key: eks.amazonaws.com/capacityType
                    operator: In
                    values:
                      - SPOT
```

### 2. Auto-Scale Nodes

Enable Cluster Autoscaler:

```bash
# Install cluster autoscaler
kubectl apply -f https://raw.githubusercontent.com/kubernetes/autoscaler/master/cluster-autoscaler/cloudprovider/aws/examples/cluster-autoscaler-autodiscover.yaml

# Configure for your cluster
kubectl -n kube-system edit deployment cluster-autoscaler
# Add: --node-group-auto-discovery=asg:tag=k8s.io/cluster-autoscaler/enabled,k8s.io/cluster-autoscaler/batch-processing-cluster
```

### 3. Use Karpenter (Advanced)

Karpenter provides more efficient auto-scaling:

```bash
# Install Karpenter
helm repo add karpenter https://charts.karpenter.sh
helm install karpenter karpenter/karpenter \
  --namespace karpenter \
  --create-namespace
```

## Troubleshooting

### Job Not Starting

```bash
# Check pod status
kubectl get pods -l job-name=batch-processing-job

# Describe pod for errors
kubectl describe pod <pod-name>

# Common issues:
# - Image pull errors: Check ECR permissions
# - Resource constraints: Check node capacity
# - IRSA issues: Verify role ARN annotation
```

### Job Keeps Failing

```bash
# Check logs
kubectl logs job/batch-processing-job

# Check exit code
kubectl get pods -l job-name=batch-processing-job -o jsonpath='{.items[0].status.containerStatuses[0].state.terminated.exitCode}'

# Increase backoffLimit
kubectl patch job batch-processing-job -p '{"spec":{"backoffLimit":5}}'
```

### CronJob Not Running

```bash
# Check if suspended
kubectl get cronjob daily-report-job -o jsonpath='{.spec.suspend}'

# Check last schedule time
kubectl get cronjob daily-report-job -o jsonpath='{.status.lastScheduleTime}'

# Check for concurrency issues
kubectl get cronjob daily-report-job -o jsonpath='{.spec.concurrencyPolicy}'
```

### IRSA/Permission Issues

```bash
# Verify service account annotation
kubectl get sa batch-processor-sa -o yaml | grep eks.amazonaws.com/role-arn

# Check if pod is using the service account
kubectl get pod <pod-name> -o jsonpath='{.spec.serviceAccountName}'

# Test AWS credentials in pod
kubectl exec -it <pod-name> -- env | grep AWS
```

## Best Practices

1. **Resource Limits**: Always set resource requests and limits
2. **Timeouts**: Use `activeDeadlineSeconds` to prevent runaway jobs
3. **Cleanup**: Set `ttlSecondsAfterFinished` to auto-delete completed jobs
4. **Idempotency**: Design jobs to be safely re-runnable
5. **Logging**: Use structured logging with job IDs
6. **Monitoring**: Set up alerts for failed jobs
7. **Security**: Use IRSA instead of hardcoded credentials
8. **Namespaces**: Isolate batch workloads in dedicated namespaces
9. **Labels**: Use labels for filtering and organization
10. **Testing**: Test jobs manually before scheduling with CronJobs

## Comparison: ECS vs EKS for Batch

| Feature | ECS | EKS |
|---------|-----|-----|
| **Complexity** | Simpler | More complex |
| **Cost** | Lower (no control plane cost) | Higher ($0.10/hr for control plane) |
| **Scheduling** | EventBridge | CronJobs, complex scheduling |
| **Parallelism** | Manual scaling | Built-in parallel jobs |
| **Ecosystem** | AWS-native | Kubernetes ecosystem |
| **Portability** | AWS-only | Multi-cloud capable |
| **Learning Curve** | Easier | Steeper |
| **Best For** | Simple batch jobs | Complex workflows, existing K8s |

## Cleanup

```bash
# Delete Kubernetes resources
kubectl delete -f k8s-manifests/

# Destroy Terraform resources
cd terraform
terraform destroy -var="eks_cluster_name=batch-processing-cluster"

# Delete EKS cluster (if created for this demo)
eksctl delete cluster --name batch-processing-cluster
```

## Next Steps

- Integrate with Argo Workflows for complex DAGs
- Add Prometheus and Grafana for monitoring
- Implement AWS Step Functions for orchestration
- Use Kubernetes Operators for advanced automation
- Add Flagger for progressive delivery
- Integrate with Spot.io for advanced spot instance management
