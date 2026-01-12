# Testing Guide

This document provides comprehensive testing procedures for the RDS DST Automation solution.

## Pre-Deployment Testing

### 1. Code Validation

```bash
# Validate Python syntax
python3 -m py_compile src/rds.py

# Check CloudFormation templates
aws cloudformation validate-template --template-body file://templates/DSTMaster.yaml
aws cloudformation validate-template --template-body file://templates/DSTAccount.yaml
```

### 2. Lambda Package Testing

```bash
# Create and test Lambda package
./deploy.sh package

# Verify package contents
unzip -l deployment/rds-function.zip
```

## Post-Deployment Testing

### 1. Manual Lambda Invocation

Test the Lambda function manually through the AWS Console or CLI:

#### DST Start Test (Spring Forward)
```bash
aws lambda invoke \
    --function-name <STACK-NAME>-function \
    --payload '{"dst": "true"}' \
    response.json

cat response.json
```

#### DST End Test (Fall Back)
```bash
aws lambda invoke \
    --function-name <STACK-NAME>-function \
    --payload '{"dst": "false"}' \
    response.json

cat response.json
```

### 2. Expected Behavior

#### Successful Execution
- **Status Code**: 200
- **SNS Notification**: Success message sent to configured email
- **CloudWatch Logs**: Detailed execution logs without errors
- **RDS Changes**: Maintenance and backup windows adjusted by ±1 hour
- **Resource Tags**: `dst` tag added with appropriate value

#### Time Window Examples

**Original Windows:**
- Maintenance: `sun:02:00-sun:03:00`
- Backup: `03:00-04:00`

**After DST Start (Spring Forward):**
- Maintenance: `sun:01:00-sun:02:00`
- Backup: `02:00-03:00`

**After DST End (Fall Back):**
- Maintenance: `sun:03:00-sun:04:00`
- Backup: `04:00-05:00`

### 3. Error Scenarios Testing

#### Invalid DST Parameter
```bash
aws lambda invoke \
    --function-name <STACK-NAME>-function \
    --payload '{"dst": "invalid"}' \
    response.json
```
**Expected**: Error response with status code 500

#### Missing IAM Permissions
Temporarily remove RDS permissions from target account role.
**Expected**: Error in CloudWatch logs, failure notification via SNS

#### Non-existent Role ARN
Update SSM parameter with invalid role ARN.
**Expected**: STS assume role failure, error notification

### 4. Integration Testing

#### Multi-Region Testing
1. Create RDS instances in multiple regions
2. Configure `REGIONS_LIST` environment variable
3. Execute Lambda function
4. Verify updates in all specified regions

#### Tag-Based Filtering
1. Create RDS resources with and without specified tags
2. Configure `TAG_LIST` environment variable
3. Execute Lambda function
4. Verify only tagged resources are updated

#### Cross-Account Testing
1. Deploy account stack in secondary AWS account
2. Create RDS resources in secondary account
3. Update master stack with secondary account role ARN
4. Execute Lambda function
5. Verify cross-account resource updates

## Monitoring and Observability Testing

### 1. CloudWatch Metrics
Monitor the following metrics during testing:
- `AWS/Lambda/Duration`
- `AWS/Lambda/Errors`
- `AWS/Lambda/Invocations`
- `AWS/Lambda/Throttles`

### 2. CloudWatch Alarms
Verify alarm triggers:
```bash
# Simulate Lambda error to test alarm
aws lambda invoke \
    --function-name <STACK-NAME>-function \
    --payload '{"invalid": "payload"}' \
    response.json
```

### 3. SNS Notifications
Confirm email notifications are received for:
- Successful DST updates
- Failed executions
- CloudWatch alarm triggers

## Performance Testing

### 1. Load Testing
Test with multiple RDS resources:
- Create 10+ RDS instances across multiple regions
- Execute Lambda function
- Monitor execution time and memory usage
- Verify all resources are processed successfully

### 2. Timeout Testing
Test Lambda timeout behavior:
- Temporarily reduce timeout to 30 seconds
- Execute with large number of resources
- Verify timeout handling and dead letter queue usage

## Security Testing

### 1. IAM Permission Testing
Verify least privilege access:
```bash
# Test with minimal permissions
aws iam simulate-principal-policy \
    --policy-source-arn <LAMBDA-ROLE-ARN> \
    --action-names rds:DescribeDBInstances \
    --resource-arns "*"
```

### 2. Encryption Testing
Verify encryption at rest and in transit:
- Check Lambda environment variable encryption
- Verify SNS topic encryption
- Confirm CloudWatch log encryption

## Rollback Testing

### 1. Stack Deletion
Test clean resource removal:
```bash
aws cloudformation delete-stack --stack-name <STACK-NAME>
aws cloudformation wait stack-delete-complete --stack-name <STACK-NAME>
```

### 2. Resource Cleanup
Verify all resources are properly removed:
- Lambda function
- IAM roles and policies
- EventBridge rules
- SNS topics and subscriptions
- CloudWatch log groups
- SSM parameters

## Automated Testing Script

Create a comprehensive test script:

```bash
#!/bin/bash
# test-solution.sh

set -e

STACK_NAME="RDSDSTTest"
FUNCTION_NAME="${STACK_NAME}-function"

echo "Starting comprehensive testing..."

# Test DST start
echo "Testing DST start..."
aws lambda invoke \
    --function-name $FUNCTION_NAME \
    --payload '{"dst": "true"}' \
    response-start.json

# Test DST end
echo "Testing DST end..."
aws lambda invoke \
    --function-name $FUNCTION_NAME \
    --payload '{"dst": "false"}' \
    response-end.json

# Test error scenario
echo "Testing error scenario..."
aws lambda invoke \
    --function-name $FUNCTION_NAME \
    --payload '{"dst": "invalid"}' \
    response-error.json

echo "Testing completed. Check response files for results."
```

## Test Environment Recommendations

### 1. Isolated Testing
- Use separate AWS account for testing
- Create dedicated RDS instances for testing
- Use non-production data only

### 2. Resource Tagging
Tag all test resources for easy identification and cleanup:
```json
{
    "Environment": "Test",
    "Purpose": "DST-Automation-Testing",
    "Owner": "YourName"
}
```

### 3. Cost Management
- Use smallest RDS instance types (db.t3.micro)
- Delete test resources after testing
- Monitor costs during extended testing periods

## Troubleshooting Common Issues

### Lambda Function Errors
- Check CloudWatch logs for detailed error messages
- Verify IAM permissions for cross-account access
- Confirm SSM parameter contains valid role ARNs

### RDS Update Failures
- Verify RDS instances are in available state
- Check for conflicting maintenance windows
- Ensure proper resource tagging

### SNS Notification Issues
- Confirm email subscription is confirmed
- Check SNS topic permissions
- Verify KMS key permissions for encryption