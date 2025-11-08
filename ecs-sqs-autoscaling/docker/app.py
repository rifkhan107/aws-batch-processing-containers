#!/usr/bin/env python3
"""
SQS-Driven Batch Processing Application
Processes messages from an SQS queue and performs work
"""

import json
import os
import sys
import time
from datetime import datetime
import boto3
from botocore.exceptions import ClientError

# Initialize AWS clients
sqs_client = boto3.client('sqs')
s3_client = boto3.client('s3')

# Environment variables
SQS_QUEUE_URL = os.environ.get('SQS_QUEUE_URL')
S3_BUCKET = os.environ.get('S3_BUCKET', 'my-batch-results')
MAX_MESSAGES = int(os.environ.get('MAX_MESSAGES', '10'))
WAIT_TIME_SECONDS = int(os.environ.get('WAIT_TIME_SECONDS', '20'))


def process_message(message_body):
    """
    Process a single message
    In real scenario: image processing, video transcoding, data transformation, etc.
    """
    print(f"[{datetime.now().isoformat()}] Processing message: {message_body}")

    try:
        data = json.loads(message_body)

        # Simulate processing work
        job_type = data.get('job_type', 'unknown')
        job_id = data.get('job_id', 'unknown')
        processing_time = data.get('processing_time', 3)

        print(f"  Job Type: {job_type}, Job ID: {job_id}")
        time.sleep(processing_time)  # Simulate work

        # Generate result
        result = {
            'job_id': job_id,
            'job_type': job_type,
            'status': 'completed',
            'processed_at': datetime.now().isoformat(),
            'processing_time_seconds': processing_time,
            'result_data': {
                'input': data,
                'output': f"Processed {job_type} successfully"
            }
        }

        print(f"  Processing completed for job {job_id}")
        return result

    except json.JSONDecodeError as e:
        print(f"  Error: Invalid JSON in message - {e}")
        raise
    except Exception as e:
        print(f"  Error processing message: {e}")
        raise


def save_result_to_s3(job_id, result):
    """Save processing result to S3"""
    try:
        key = f"results/{datetime.now().strftime('%Y/%m/%d')}/{job_id}.json"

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
        return False


def process_messages():
    """Main message processing loop"""
    if not SQS_QUEUE_URL:
        print("ERROR: SQS_QUEUE_URL environment variable not set")
        return 1

    print(f"[{datetime.now().isoformat()}] Starting SQS message processor")
    print(f"Queue URL: {SQS_QUEUE_URL}")
    print(f"Max Messages: {MAX_MESSAGES}")
    print(f"S3 Bucket: {S3_BUCKET}")

    messages_processed = 0
    messages_failed = 0

    while messages_processed < MAX_MESSAGES:
        try:
            # Receive messages from SQS
            print(f"\n[{datetime.now().isoformat()}] Polling for messages...")

            response = sqs_client.receive_message(
                QueueUrl=SQS_QUEUE_URL,
                MaxNumberOfMessages=1,
                WaitTimeSeconds=WAIT_TIME_SECONDS,
                VisibilityTimeout=300  # 5 minutes
            )

            messages = response.get('Messages', [])

            if not messages:
                print("No messages available. Exiting.")
                break

            for message in messages:
                receipt_handle = message['ReceiptHandle']
                message_body = message['Body']

                try:
                    # Process the message
                    result = process_message(message_body)

                    # Save result to S3
                    if save_result_to_s3(result['job_id'], result):
                        # Delete message from queue on success
                        sqs_client.delete_message(
                            QueueUrl=SQS_QUEUE_URL,
                            ReceiptHandle=receipt_handle
                        )
                        print(f"  Message deleted from queue")
                        messages_processed += 1
                    else:
                        print(f"  Failed to save result, message will be retried")
                        messages_failed += 1

                except Exception as e:
                    print(f"  Error processing message: {e}")
                    messages_failed += 1
                    # Message will become visible again after visibility timeout

        except ClientError as e:
            print(f"Error receiving messages: {e}")
            time.sleep(5)  # Back off on errors

        except KeyboardInterrupt:
            print("\nShutdown requested, exiting gracefully...")
            break

    # Print summary
    print(f"\n[{datetime.now().isoformat()}] Processing Summary:")
    print(f"  Messages Processed: {messages_processed}")
    print(f"  Messages Failed: {messages_failed}")

    return 0 if messages_failed == 0 else 1


if __name__ == '__main__':
    exit_code = process_messages()
    sys.exit(exit_code)
