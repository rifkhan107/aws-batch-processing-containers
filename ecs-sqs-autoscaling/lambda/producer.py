"""
Lambda function to generate sample messages to SQS queue
This simulates an event source that triggers batch processing
"""

import json
import os
import uuid
import random
import boto3

sqs_client = boto3.client('sqs')
QUEUE_URL = os.environ['QUEUE_URL']

JOB_TYPES = ['image-processing', 'video-transcoding', 'data-transformation', 'report-generation']


def lambda_handler(event, context):
    """
    Generate and send messages to SQS queue
    Can be triggered by:
    - API Gateway (manual testing)
    - S3 events (file uploads)
    - EventBridge (scheduled)
    - Other AWS services
    """

    # Determine number of messages to send
    num_messages = event.get('num_messages', 5)

    sent_messages = []

    for i in range(num_messages):
        job_id = str(uuid.uuid4())
        job_type = random.choice(JOB_TYPES)

        message = {
            'job_id': job_id,
            'job_type': job_type,
            'processing_time': random.randint(2, 8),  # seconds
            'metadata': {
                'source': 'lambda-producer',
                'index': i,
                'priority': random.choice(['low', 'medium', 'high'])
            }
        }

        try:
            response = sqs_client.send_message(
                QueueUrl=QUEUE_URL,
                MessageBody=json.dumps(message),
                MessageAttributes={
                    'JobType': {
                        'StringValue': job_type,
                        'DataType': 'String'
                    }
                }
            )

            sent_messages.append({
                'job_id': job_id,
                'job_type': job_type,
                'message_id': response['MessageId']
            })

            print(f"Sent message: {job_id} ({job_type})")

        except Exception as e:
            print(f"Error sending message: {e}")
            return {
                'statusCode': 500,
                'body': json.dumps({'error': str(e)})
            }

    return {
        'statusCode': 200,
        'body': json.dumps({
            'message': f'Successfully sent {len(sent_messages)} messages to queue',
            'messages': sent_messages
        })
    }
