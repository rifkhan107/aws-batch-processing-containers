#!/usr/bin/env python3
"""
Kubernetes Job/CronJob Batch Processing Application
Generic batch processor that can run as Kubernetes Job or CronJob
"""

import json
import os
import sys
import time
from datetime import datetime
import boto3
from botocore.exceptions import ClientError

# Initialize AWS clients
s3_client = boto3.client('s3')

# Environment variables
JOB_TYPE = os.environ.get('JOB_TYPE', 'default')
JOB_ID = os.environ.get('JOB_ID', 'unknown')
S3_BUCKET = os.environ.get('S3_BUCKET', '')
INPUT_DATA = os.environ.get('INPUT_DATA', '{}')


def process_batch_job():
    """
    Main batch job processing logic
    This can be customized for different job types
    """
    print(f"[{datetime.now().isoformat()}] Starting batch job")
    print(f"  Job Type: {JOB_TYPE}")
    print(f"  Job ID: {JOB_ID}")
    print(f"  S3 Bucket: {S3_BUCKET}")

    try:
        # Parse input data
        input_data = json.loads(INPUT_DATA) if INPUT_DATA else {}
        print(f"  Input Data: {json.dumps(input_data, indent=2)}")

        # Simulate different job types
        if JOB_TYPE == 'data-processing':
            result = process_data(input_data)
        elif JOB_TYPE == 'report-generation':
            result = generate_report(input_data)
        elif JOB_TYPE == 'cleanup':
            result = cleanup_old_data(input_data)
        elif JOB_TYPE == 'ml-training':
            result = train_model(input_data)
        else:
            result = default_processing(input_data)

        # Save result to S3 if bucket is configured
        if S3_BUCKET:
            save_to_s3(result)

        print(f"[{datetime.now().isoformat()}] Batch job completed successfully")
        return result

    except Exception as e:
        print(f"[{datetime.now().isoformat()}] ERROR: {e}")
        raise


def default_processing(input_data):
    """Default processing logic"""
    print("  Executing default processing...")
    time.sleep(5)

    return {
        'job_id': JOB_ID,
        'job_type': JOB_TYPE,
        'status': 'completed',
        'completed_at': datetime.now().isoformat(),
        'result': 'Default processing completed',
        'input': input_data
    }


def process_data(input_data):
    """Data processing job"""
    print("  Processing data...")

    # Simulate data processing
    num_records = input_data.get('num_records', 1000)
    print(f"  Processing {num_records} records")

    time.sleep(10)  # Simulate work

    return {
        'job_id': JOB_ID,
        'job_type': JOB_TYPE,
        'status': 'completed',
        'completed_at': datetime.now().isoformat(),
        'records_processed': num_records,
        'result': f'Successfully processed {num_records} records'
    }


def generate_report(input_data):
    """Report generation job"""
    print("  Generating report...")

    report_type = input_data.get('report_type', 'daily')
    print(f"  Report Type: {report_type}")

    time.sleep(8)  # Simulate report generation

    return {
        'job_id': JOB_ID,
        'job_type': JOB_TYPE,
        'status': 'completed',
        'completed_at': datetime.now().isoformat(),
        'report_type': report_type,
        'report_data': {
            'total_sales': 125000,
            'total_orders': 450,
            'average_order_value': 277.78
        }
    }


def cleanup_old_data(input_data):
    """Cleanup job"""
    print("  Cleaning up old data...")

    days_old = input_data.get('days_old', 30)
    print(f"  Removing data older than {days_old} days")

    time.sleep(6)  # Simulate cleanup

    return {
        'job_id': JOB_ID,
        'job_type': JOB_TYPE,
        'status': 'completed',
        'completed_at': datetime.now().isoformat(),
        'files_deleted': 245,
        'space_freed_gb': 12.5
    }


def train_model(input_data):
    """ML training job"""
    print("  Training machine learning model...")

    model_name = input_data.get('model_name', 'default-model')
    epochs = input_data.get('epochs', 10)

    print(f"  Model: {model_name}")
    print(f"  Epochs: {epochs}")

    # Simulate training
    time.sleep(15)

    return {
        'job_id': JOB_ID,
        'job_type': JOB_TYPE,
        'status': 'completed',
        'completed_at': datetime.now().isoformat(),
        'model_name': model_name,
        'epochs': epochs,
        'accuracy': 0.94,
        'loss': 0.15
    }


def save_to_s3(result):
    """Save result to S3"""
    try:
        key = f"results/{JOB_TYPE}/{datetime.now().strftime('%Y/%m/%d')}/{JOB_ID}.json"

        s3_client.put_object(
            Bucket=S3_BUCKET,
            Key=key,
            Body=json.dumps(result, indent=2),
            ContentType='application/json'
        )

        print(f"  Result saved to s3://{S3_BUCKET}/{key}")
        return True

    except ClientError as e:
        print(f"  Error saving to S3: {e}")
        # Don't fail the job if S3 save fails
        return False


def main():
    """Main entry point"""
    print("=" * 60)
    print(f"Kubernetes Batch Job Runner")
    print(f"Started at: {datetime.now().isoformat()}")
    print("=" * 60)

    try:
        result = process_batch_job()

        print("\n" + "=" * 60)
        print("Job Result:")
        print(json.dumps(result, indent=2))
        print("=" * 60)

        return 0

    except Exception as e:
        print("\n" + "=" * 60)
        print(f"Job Failed: {e}")
        print("=" * 60)
        return 1


if __name__ == '__main__':
    exit_code = main()
    sys.exit(exit_code)
