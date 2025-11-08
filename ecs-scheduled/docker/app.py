#!/usr/bin/env python3
"""
Batch Processing Application - Scheduled Task Example
Simulates a daily report generation job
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
sns_client = boto3.client('sns')

# Environment variables
S3_BUCKET = os.environ.get('S3_BUCKET', 'my-batch-reports')
SNS_TOPIC_ARN = os.environ.get('SNS_TOPIC_ARN', '')
JOB_NAME = os.environ.get('JOB_NAME', 'daily-report')


def generate_report():
    """
    Simulates report generation logic
    In real scenario: query database, process data, generate report
    """
    print(f"[{datetime.now().isoformat()}] Starting report generation...")

    # Simulate some processing time
    time.sleep(5)

    # Generate mock report data
    report_data = {
        'report_date': datetime.now().strftime('%Y-%m-%d'),
        'job_name': JOB_NAME,
        'metrics': {
            'total_records': 15000,
            'processed_successfully': 14850,
            'failed': 150,
            'processing_time_seconds': 5
        },
        'summary': 'Daily batch processing completed successfully'
    }

    print(f"Report data generated: {json.dumps(report_data, indent=2)}")
    return report_data


def upload_to_s3(report_data):
    """Upload report to S3 bucket"""
    try:
        filename = f"reports/{JOB_NAME}/{datetime.now().strftime('%Y/%m/%d')}/report.json"

        s3_client.put_object(
            Bucket=S3_BUCKET,
            Key=filename,
            Body=json.dumps(report_data, indent=2),
            ContentType='application/json'
        )

        print(f"[{datetime.now().isoformat()}] Report uploaded to s3://{S3_BUCKET}/{filename}")
        return filename

    except ClientError as e:
        print(f"Error uploading to S3: {e}")
        raise


def send_notification(success, report_path='', error_message=''):
    """Send SNS notification about job status"""
    if not SNS_TOPIC_ARN:
        print("SNS_TOPIC_ARN not configured, skipping notification")
        return

    try:
        if success:
            subject = f"Batch Job Success: {JOB_NAME}"
            message = f"""
Batch Job Completed Successfully

Job Name: {JOB_NAME}
Completion Time: {datetime.now().isoformat()}
Report Location: s3://{S3_BUCKET}/{report_path}

This is an automated notification from your ECS batch processing job.
            """
        else:
            subject = f"Batch Job Failed: {JOB_NAME}"
            message = f"""
Batch Job Failed

Job Name: {JOB_NAME}
Failure Time: {datetime.now().isoformat()}
Error: {error_message}

Please check CloudWatch Logs for more details.
            """

        sns_client.publish(
            TopicArn=SNS_TOPIC_ARN,
            Subject=subject,
            Message=message
        )

        print(f"[{datetime.now().isoformat()}] Notification sent to SNS")

    except ClientError as e:
        print(f"Error sending SNS notification: {e}")
        # Don't fail the job if notification fails


def main():
    """Main execution function"""
    print(f"[{datetime.now().isoformat()}] Starting batch job: {JOB_NAME}")
    print(f"Configuration: S3_BUCKET={S3_BUCKET}, SNS_TOPIC_ARN={SNS_TOPIC_ARN}")

    try:
        # Generate report
        report_data = generate_report()

        # Upload to S3
        report_path = upload_to_s3(report_data)

        # Send success notification
        send_notification(success=True, report_path=report_path)

        print(f"[{datetime.now().isoformat()}] Batch job completed successfully")
        return 0

    except Exception as e:
        error_message = str(e)
        print(f"[{datetime.now().isoformat()}] Batch job failed: {error_message}")

        # Send failure notification
        send_notification(success=False, error_message=error_message)

        return 1


if __name__ == '__main__':
    exit_code = main()
    sys.exit(exit_code)
