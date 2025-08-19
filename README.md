# Automating Amazon RDS Backup and Maintenance Windows for Daylight Saving Time Shifts

Automated serverless solution using EventBridge and Lambda to adjust RDS maintenance and backup windows during Daylight Saving Time (DST) transitions.

## Overview

This solution addresses the challenge of maintaining consistent RDS backup and maintenance windows when DST changes occur. Since Amazon RDS operates on UTC, DST shifts can misalign intended maintenance schedules with actual execution times. This automated solution eliminates manual intervention and reduces operational overhead.

## Solution Architecture

1. **EventBridge** triggers Lambda function on DST transitions
2. **Lambda function** assumes IAM role in target account and updates RDS windows
3. **Lambda** captures execution results for reporting
4. **SNS notifications** deliver status updates
5. **Resource tagging** prevents duplicate updates on manual runs

### Components
- **Lambda Function**: Core automation logic (`rds.py`)
- **CloudFormation Templates**: Infrastructure deployment
- **Cross-Account Access**: IAM roles for multi-account operations
- **EventBridge Rules**: Scheduled execution for DST transitions

## Files

- `rds.py` - Lambda function implementation
- `DSTMaster.yaml` - Master account CloudFormation template
- `DSTAccount.yaml` - Target account IAM role template
- `rds-function.zip` - Lambda deployment package

## Features

- Cross-account RDS resource management
- Support for both RDS instances and clusters
- Tag-based resource filtering
- SNS notifications for operation status
- CloudWatch monitoring and alarms
- Configurable regions and schedules

## Deployment Steps

### Step 1: Deploy Core Functionality in Designated AWS Account
Deploy `DSTMaster.yaml` to create EventBridge rules, Lambda function, SSM parameter, and SNS topic:

```bash
aws cloudformation create-stack \
  --stack-name RDSDSTMasterStack \
  --template-body file://DSTMaster.yaml \
  --parameters \
    ParameterKey=LambdaS3Bucket,ParameterValue=<S3_BUCKET> \
    ParameterKey=AlertEmail,ParameterValue=<EMAIL> \
    ParameterKey=DSTAccountRoleArns,ParameterValue="*" \
  --capabilities CAPABILITY_NAMED_IAM
```

**Note**: Use `"*"` for DSTAccountRoleArns on first deployment. Update in Step 3.

### Step 2: Deploy IAM Permissions in Target AWS Account
Deploy `DSTAccount.yaml` in each account hosting RDS resources:

```bash
aws cloudformation create-stack \
  --stack-name RDSDSTAccountStack \
  --template-body file://DSTAccount.yaml \
  --parameters ParameterKey=DSTMasterLambdaRoleArn,ParameterValue=<LAMBDA_ROLE_ARN> \
  --capabilities CAPABILITY_NAMED_IAM
```

### Step 3: Update IAM Role ARNs in Designated Account
Update the master stack with the role ARNs generated from Step 2:

```bash
aws cloudformation update-stack \
  --stack-name RDSDSTMasterStack \
  --use-previous-template \
  --parameters \
    ParameterKey=DSTAccountRoleArns,ParameterValue=<COMMA_SEPARATED_ROLE_ARNS> \
  --capabilities CAPABILITY_NAMED_IAM
```

## Configuration

### Environment Variables
- `REGIONS_LIST` - Comma-separated AWS regions
- `TAG_LIST` - Resource filtering tags (key=value format)
- `TOPIC_ARN` - SNS topic for notifications

### Default Schedules
- **DST Start**: Second Sunday in March at 8:00 UTC
- **DST End**: First Sunday in November at 8:00 UTC

## Testing the Solution

Test in non-production environment first. Manual execution via Lambda console:

```json
{
  "dst": "true"
}
```

**Parameters:**
- `"true"` - DST starting (spring forward)
- `"false"` - DST ending (fall back)

## Requirements

- Python 3.11
- boto3
- Cross-account IAM roles with RDS permissions
- S3 bucket for Lambda deployment package

## Permissions

### Master Account Role
- SSM parameter access
- SNS publish
- STS assume role
- CloudWatch logs

### Target Account Role
- RDS describe/modify operations
- RDS tagging operations

## Clean Up

To avoid future charges, delete CloudFormation stacks in both designated and target accounts:

```bash
aws cloudformation delete-stack --stack-name RDSDSTMasterStack
aws cloudformation delete-stack --stack-name RDSDSTAccountStack
```

## Benefits

This solution is valuable for organizations that:
- Operate across multiple time zones
- Have strict maintenance window requirements
- Need consistent scheduling relative to business hours
- Want to reduce operational overhead and eliminate manual processes

## Monitoring

- CloudWatch alarm for Lambda function errors
- SNS notifications for operation status
- CloudWatch logs for troubleshooting