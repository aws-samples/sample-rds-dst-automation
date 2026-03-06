# Automating Amazon RDS Backup and Maintenance Windows for Daylight Saving Time Shifts

This sample demonstrates an automated serverless solution using Amazon EventBridge and AWS Lambda to adjust RDS maintenance and backup windows during Daylight Saving Time (DST) transitions.

## Table of Contents
- [Overview](#overview)
- [Solution Architecture](#solution-architecture)
- [Prerequisites](#prerequisites)
- [Deployment](#deployment)
- [Testing](#testing)
- [Configuration](#configuration)
- [Monitoring](#monitoring)
- [Clean Up](#clean-up)
- [Security](#security)
- [Contributing](#contributing)
- [License](#license)

## Overview

This solution addresses the challenge of maintaining consistent RDS backup and maintenance windows when DST changes occur. Since Amazon RDS operates on UTC, DST shifts can misalign intended maintenance schedules with actual execution times. This automated solution eliminates manual intervention and reduces operational overhead.

## Solution Architecture

1. **EventBridge** triggers Lambda function on DST transitions
2. **Lambda function** assumes IAM role in target account and updates RDS windows
3. **Lambda** captures execution results for reporting
4. **SNS notifications** deliver status updates
5. **Resource tagging** serves two purposes:
   - **Duplicate prevention**: DST tag tracks processing status to prevent duplicate updates
   - **Selective filtering**: Custom tags enable processing only specific RDS resources

### Components
- **Lambda Function**: Core automation logic (`rds.py`)
- **CloudFormation Templates**: Infrastructure deployment
- **Cross-Account Access**: IAM roles for multi-account operations
- **EventBridge Rules**: Scheduled execution for DST transitions

### Resource Processing
The solution processes three types of RDS resources:
1. **Standalone RDS Instances**: Updates both maintenance and backup windows
2. **Aurora Clusters**: Updates cluster-level maintenance and backup windows
3. **Aurora Cluster Member Instances**: Updates instance-level maintenance windows (backup windows are inherited from the cluster and cannot be modified at the instance level)

## Files

- `src/rds.py` - Lambda function implementation
- `templates/DSTMaster.yaml` - Master account CloudFormation template
- `templates/DSTAccount.yaml` - Target account IAM role template
- `deploy.sh` - Automated deployment script
- `deployment/` - Directory for generated Lambda package (created during deployment)

## Features

- **Cross-account RDS resource management** - Manage RDS instances across multiple AWS accounts
- **Multi-resource support** - Handles RDS instances, Aurora clusters, and Aurora cluster member instances
- **Comprehensive window management** - Updates both maintenance and backup windows for standalone resources, and maintenance windows for Aurora cluster members
- **Tag-based resource filtering** - Selectively process resources using custom tags (e.g., `Environment=Production`)
- **Duplicate prevention** - Automatic DST tag management prevents redundant updates
- **SNS notifications** - Real-time alerts for operation status and errors
- **CloudWatch monitoring** - Comprehensive logging and error alarms
- **Multi-region support** - Process RDS resources across multiple AWS regions
- **Configurable schedules** - Customize DST transition dates and times

## Prerequisites

Before deploying this solution, ensure you have:

- AWS CLI configured with appropriate permissions
- Python 3.11 or later
- An S3 bucket for Lambda deployment package
- Email address for SNS notifications
- Cross-account access if managing RDS resources in multiple accounts

### Required AWS Permissions

The deploying user/role needs permissions for:
- CloudFormation stack operations
- IAM role and policy creation
- Lambda function management
- EventBridge rule creation
- SNS topic and subscription management
- SSM parameter operations

## Deployment

You can deploy this solution using either the automated deployment script or manual CloudFormation commands.

### Option 1: Automated Deployment (Recommended)

The `deploy.sh` script automates the deployment process with built-in validation and error handling.

**Understanding Region Parameters:**

This solution uses two different region concepts:

1. **RDS Regions** (`regions` parameter): AWS regions where your RDS instances are located. The Lambda function will scan these regions for RDS instances to update.

2. **Deployment Region** (`deploy-region` parameter): AWS region where the CloudFormation stack (Lambda, EventBridge, SNS) will be deployed. This must match your S3 bucket region.

**Key Points:**
- The Lambda function can manage RDS instances in any region, regardless of where the stack is deployed
- If you omit `deploy-region`, the stack deploys to your AWS CLI default region
- Your S3 bucket must be in the same region as the stack deployment

**Script Usage:**
```bash
./deploy.sh {master|account|package} [arguments]
```

#### Step 1: Deploy Master Stack
```bash
./deploy.sh master <master-stack-name> <s3-bucket> <alert-email> [regions] [tags] [deploy-region] [dst-start] [dst-end]
```

**Example (US/Canada - default):**
```bash
./deploy.sh master RDSDSTMasterStack my-deployment-bucket user@example.com "us-east-1,us-west-2" "Environment=Production"
```

**Example (Europe):**
```bash
# Deploy stack in eu-west-1, manage RDS instances in eu-west-1 and eu-central-1
./deploy.sh master RDSDSTMasterStack my-eu-bucket user@example.com "eu-west-1,eu-central-1" "Environment=Production" "eu-west-1" "0 1 ? MAR 0#5 *" "0 1 ? OCT 0#5 *"
```

**Example (Australia):**
```bash
# Deploy stack in ap-southeast-2, manage RDS instances in ap-southeast-2
./deploy.sh master RDSDSTMasterStack my-au-bucket user@example.com "ap-southeast-2" "Environment=Production" "ap-southeast-2" "0 16 ? OCT 1#1 *" "0 16 ? APR 1#1 *"
```

**Parameters:**
- `<master-stack-name>`: CloudFormation stack name (e.g., `RDSDSTMasterStack`)
- `<s3-bucket>`: S3 bucket for Lambda deployment package
- `<alert-email>`: Email address for SNS notifications
- `[regions]`: (Optional) Comma-separated AWS regions where RDS instances are located (default: `us-east-1,us-east-2`)
- `[tags]`: (Optional) Tag filtering for RDS resources (default: `none`)
- `[deploy-region]`: (Optional) AWS region where the CloudFormation stack will be deployed. Must match the S3 bucket region. If omitted, uses your AWS CLI default region. Use this when your S3 bucket is in a different region than your CLI default.
- `[dst-start]`: (Optional) DST start cron expression (default: `0 8 ? MAR 1#2 *`)
- `[dst-end]`: (Optional) DST end cron expression (default: `0 8 ? NOV 1#1 *`)

**What this does:**
- Creates the Lambda deployment package
- Uploads it to S3
- Deploys the master CloudFormation stack
- Outputs the Lambda Execution Role ARN (save this for Step 2)

**Important Notes:**
- The `regions` parameter specifies which AWS regions the Lambda function will scan for RDS instances
- The `deploy-region` parameter specifies where the CloudFormation stack itself is deployed
- The S3 bucket must be in the same region as the `deploy-region` (or your AWS CLI default region if not specified)
- The Lambda function can manage RDS instances in any region listed in `regions`, regardless of where the stack is deployed

#### Step 2: Deploy Account Stack
```bash
./deploy.sh account <account-stack-name> <lambda-role-arn>
```

**Example:**
```bash
./deploy.sh account RDSDSTAccountStack arn:aws:iam::123456789012:role/RDSDSTMasterStack-LambdaExecutionRole-ABC123
```

**Parameters:**
- `<account-stack-name>`: CloudFormation stack name (e.g., `RDSDSTAccountStack`)
- `<lambda-role-arn>`: Lambda Execution Role ARN from Step 1

**What this does:**
- Deploys the account stack with IAM role
- Outputs the Account Role ARN (save this for Step 3)

#### Step 3: Update Master Stack
```bash
./deploy.sh update <master-stack-name> <account-role-arns> [--append]
```

**Example (first account - replaces wildcard):**
```bash
./deploy.sh update RDSDSTMasterStack arn:aws:iam::123456789012:role/RDSDSTAccountStack-Role-ABC123
```

**Example (adding additional accounts - preserves existing):**
```bash
./deploy.sh update RDSDSTMasterStack arn:aws:iam::999999999999:role/NewAccount-Role --append
```

**Example (multiple accounts at once):**
```bash
./deploy.sh update RDSDSTMasterStack "arn:aws:iam::111111111111:role/Role1,arn:aws:iam::222222222222:role/Role2"
```

**Parameters:**
- `<master-stack-name>`: Master stack name from Step 1
- `<account-role-arns>`: Account Role ARN(s) from Step 2 (comma-separated for multiple accounts)
- `[--append]`: Optional flag to append new ARNs to existing ones instead of replacing

**What this does:**
- Updates the master stack with account role ARNs
- Preserves all other stack parameters
- Enables Lambda to assume roles in target accounts
- With `--append` flag: Adds new ARNs to existing ones (useful when adding more accounts later)

**Optional: Package Only**
To create the Lambda package without deploying:
```bash
./deploy.sh package
```

### Option 2: Manual Deployment

#### Step 1: Create Lambda Package
```bash
# Create deployment directory
mkdir -p deployment

# Create Lambda package
cd src
zip -r ../deployment/rds-function.zip rds.py
cd ..

# Upload to S3
aws s3 cp deployment/rds-function.zip s3://<S3-BUCKET>/

# Clean up (optional)
rm -rf deployment
```

#### Step 2: Deploy Master Stack
```bash
aws cloudformation create-stack \
  --stack-name <master-stack-name> \
  --template-body file://templates/DSTMaster.yaml \
  --parameters \
    ParameterKey=LambdaS3Bucket,ParameterValue=<s3-bucket> \
    ParameterKey=AlertEmail,ParameterValue=<email> \
    ParameterKey=Regions,ParameterValue=us-east-1\\,us-east-2 \
    ParameterKey=Tags,ParameterValue=none \
    ParameterKey=DSTStartScheduleExpression,ParameterValue="0 8 ? MAR 1#2 *" \
    ParameterKey=DSTEndScheduleExpression,ParameterValue="0 8 ? NOV 1#1 *" \
    ParameterKey=DSTAccountRoleArns,ParameterValue="*" \
  --capabilities CAPABILITY_NAMED_IAM
```

**Note**: 
- Use `"*"` for DSTAccountRoleArns initially. Update in Step 4.
- Customize `DSTStartScheduleExpression` and `DSTEndScheduleExpression` for your region (see [DST Schedules](#dst-schedules))
- To specify multiple tags, escape commas with `\\` (e.g., `ParameterKey=Tags,ParameterValue=Environment=Production\\,Project=MyApp`)

**Example for Europe:**
```bash
aws cloudformation create-stack \
  --stack-name <master-stack-name> \
  --template-body file://templates/DSTMaster.yaml \
  --parameters \
    ParameterKey=LambdaS3Bucket,ParameterValue=<s3-bucket> \
    ParameterKey=AlertEmail,ParameterValue=<email> \
    ParameterKey=Regions,ParameterValue=eu-west-1\\,eu-central-1 \
    ParameterKey=Tags,ParameterValue=none \
    ParameterKey=DSTStartScheduleExpression,ParameterValue="0 1 ? MAR 0#5 *" \
    ParameterKey=DSTEndScheduleExpression,ParameterValue="0 1 ? OCT 0#5 *" \
    ParameterKey=DSTAccountRoleArns,ParameterValue="*" \
  --capabilities CAPABILITY_NAMED_IAM
```

**Wait for Stack Creation:**
```bash
# Wait for the stack to complete
aws cloudformation wait stack-create-complete --stack-name <master-stack-name>
```

**Retrieve Lambda Role ARN:**
```bash
# Get the Lambda Execution Role ARN (needed for Step 3)
aws cloudformation describe-stacks \
  --stack-name <master-stack-name> \
  --query 'Stacks[0].Outputs[?OutputKey==`LambdaExecutionRoleArn`].OutputValue' \
  --output text
```

Save this ARN value - you'll need it for the next step.

#### Step 3: Deploy Account Stack
```bash
aws cloudformation create-stack \
  --stack-name <account-stack-name> \
  --template-body file://templates/DSTAccount.yaml \
  --parameters ParameterKey=DSTMasterLambdaRoleArn,ParameterValue=<lambda-role-arn> \
  --capabilities CAPABILITY_NAMED_IAM
```

**Note**: Replace `<lambda-role-arn>` with the Lambda Execution Role ARN retrieved from Step 2.

**Wait for Stack Creation:**
```bash
# Wait for the stack to complete
aws cloudformation wait stack-create-complete --stack-name <account-stack-name>
```

**Retrieve Account Role ARN:**
```bash
# Get the Account Role ARN (needed for Step 4)
aws cloudformation describe-stacks \
  --stack-name <account-stack-name> \
  --query 'Stacks[0].Outputs[?OutputKey==`DSTAccountRoleArn`].OutputValue' \
  --output text
```

Save this ARN value - you'll need it for the next step.

#### Step 4: Update Master Stack
```bash
aws cloudformation update-stack \
  --stack-name <master-stack-name> \
  --use-previous-template \
  --parameters \
    ParameterKey=LambdaS3Bucket,UsePreviousValue=true \
    ParameterKey=AlertEmail,UsePreviousValue=true \
    ParameterKey=Regions,UsePreviousValue=true \
    ParameterKey=Tags,UsePreviousValue=true \
    ParameterKey=DSTStartScheduleExpression,UsePreviousValue=true \
    ParameterKey=DSTEndScheduleExpression,UsePreviousValue=true \
    ParameterKey=DSTAccountRoleArns,ParameterValue=<account-role-arn> \
  --capabilities CAPABILITY_NAMED_IAM
```

**Note**: 
- Replace `<account-role-arn>` with the account role ARN from Step 3
- For multiple accounts, use comma-separated ARNs: `arn:aws:iam::111111111111:role/Role1\\,arn:aws:iam::222222222222:role/Role2`
- When adding new role ARNs, you must include ALL existing ARNs plus the new ones (CloudFormation replaces, not appends)
- All parameters must be specified with either new values or `UsePreviousValue=true`

**Wait for Stack Update:**
```bash
# Wait for the stack update to complete
aws cloudformation wait stack-update-complete --stack-name <master-stack-name>
```

**Deployment Complete!** Your RDS DST automation solution is now fully configured. You can proceed directly to the [Testing](#testing) section to verify the setup, or continue reading about configuration options below.

## Configuration

### Environment Variables
- **REGIONS_LIST** - Comma-separated AWS regions (e.g., `us-east-1,us-west-2`)
- **TAG_LIST** - Resource filtering tags in key=value format (e.g., `Environment=Production,Project=MyApp`)
- **TOPIC_ARN** - SNS topic for notifications

### Updating DST Schedules After Deployment

If you need to change DST schedules after initial deployment (e.g., moving from US to EU schedules), update the CloudFormation stack:

```bash
aws cloudformation update-stack \
  --stack-name <master-stack-name> \
  --use-previous-template \
  --parameters \
    ParameterKey=LambdaS3Bucket,UsePreviousValue=true \
    ParameterKey=AlertEmail,UsePreviousValue=true \
    ParameterKey=Regions,UsePreviousValue=true \
    ParameterKey=Tags,UsePreviousValue=true \
    ParameterKey=DSTAccountRoleArns,UsePreviousValue=true \
    ParameterKey=DSTStartScheduleExpression,ParameterValue="0 1 ? MAR 0#5 *" \
    ParameterKey=DSTEndScheduleExpression,ParameterValue="0 1 ? OCT 0#5 *" \
  --capabilities CAPABILITY_NAMED_IAM
```

This updates only the DST schedule parameters while preserving all other configuration.

### Tag-Based Resource Filtering

The solution uses two types of tags:

#### 1. Custom Filter Tags (TAG_LIST)
Define which RDS resources to process using custom tags. Resources matching **any** of the specified tags will be updated.

**Examples:**
```bash
# Process only production resources
TAG_LIST=Environment=Production

# Process resources matching any of the specified tags (OR logic)
TAG_LIST=Environment=Production,Project=MyApp

# Process all resources (no filtering)
TAG_LIST=none
```

**Note**: When passing multiple tags in CloudFormation CLI commands, escape commas with `\\` to prevent CloudFormation from splitting the value:
```bash
ParameterKey=Tags,ParameterValue=Environment=Production\\,Project=MyApp
```

#### 2. DST Status Tag (Automatic)
The solution automatically manages a `dst` tag on each processed resource:
- **First Processing**: When a resource is processed for the first time, the `dst` tag is created and set based on the operation (`"true"` for DST start, `"false"` for DST end)
- **Subsequent Runs**: The tag value is updated to reflect the latest DST operation
- **Duplicate Prevention**: Resources whose `dst` tag already matches the current operation value are skipped, preventing redundant updates during the same DST transition

**Example workflow:**
1. DST Start runs → Updates windows → Sets `dst=true` (tag created if it doesn't exist)
2. DST Start runs again → Skips resources with `dst=true` (duplicate prevention)
3. DST End runs → Updates windows → Sets `dst=false`

### DST Schedules

The solution uses EventBridge cron expressions to trigger Lambda execution during DST transitions. Default schedules follow US/Canada DST rules, but you can customize them for any region.

#### Default Schedules (US/Canada)
- **DST Start**: Second Sunday in March at 8:00 UTC (`0 8 ? MAR 1#2 *`)
- **DST End**: First Sunday in November at 8:00 UTC (`0 8 ? NOV 1#1 *`)

#### Customizing for Different Regions

Different countries observe DST on different dates. You can customize the schedules during deployment:

**Europe (EU)** - Last Sunday in March and October at 1:00 UTC:
- DST Start: `0 1 ? MAR 0#5 *`
- DST End: `0 1 ? OCT 0#5 *`

**Australia** - First Sunday in October and April at 16:00 UTC:
- DST Start: `0 16 ? OCT 1#1 *`
- DST End: `0 16 ? APR 1#1 *`

**New Zealand** - Last Sunday in September and first Sunday in April at 14:00 UTC:
- DST Start: `0 14 ? SEP 0#5 *`
- DST End: `0 14 ? APR 1#1 *`

**Chile** - First Sunday in September and first Sunday in April at 4:00 UTC:
- DST Start: `0 4 ? SEP 1#1 *`
- DST End: `0 4 ? APR 1#1 *`

#### Cron Expression Format

EventBridge cron expressions use the format: `minute hour day-of-month month day-of-week year`

Key patterns for DST schedules:
- `1#1` = First occurrence of the day (e.g., first Sunday)
- `1#2` = Second occurrence of the day (e.g., second Sunday)
- `0#5` = Last occurrence of the day (e.g., last Sunday)
- `0` = Sunday, `1` = Monday, etc.

For more details, see [EventBridge cron expressions documentation](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-cron-expressions.html).

#### Countries Without DST

Many countries and regions do not observe DST, including most of Asia, Africa, and parts of South America. If your RDS instances are in regions that don't observe DST, this solution may not be necessary. However, if you have a global deployment with some regions observing DST and others not, you can:

1. Deploy separate stacks for different regions with appropriate schedules
2. Use tag-based filtering to target only resources in DST-observing regions
3. Disable EventBridge rules for regions that don't observe DST

## Testing

### Prerequisites for Testing
- Solution deployed following the [Deployment](#deployment) steps
- RDS instances with appropriate tags for filtering
- AWS CLI configured with appropriate permissions

### Manual Testing via AWS CLI

Test the Lambda function manually using AWS CLI:

#### DST Start Test (Spring Forward)
```bash
aws lambda invoke \
  --function-name <master-stack-name>-function \
  --payload '{"dst": "true"}' \
  --cli-binary-format raw-in-base64-out \
  response.json

cat response.json
```

#### DST End Test (Fall Back)
```bash
aws lambda invoke \
  --function-name <master-stack-name>-function \
  --payload '{"dst": "false"}' \
  --cli-binary-format raw-in-base64-out \
  response.json

cat response.json
```

### Expected Results

#### Successful Execution
- **Status Code**: 200
- **Response**: `{"statusCode": 200, "message": "Successfully Started/Ended DST"}`
- **RDS Changes**: Maintenance and backup windows adjusted by ±1 hour
- **Tags**: `dst` tag updated with operation value
- **Notifications**: SNS success notification sent

#### Time Window Examples
**Original Windows:**
- Maintenance: `sun:02:00-sun:03:00`
- Backup: `03:00-04:00`

**After DST Start (Spring Forward):**
- Maintenance: `sun:01:00-sun:02:00` (1 hour earlier)
- Backup: `02:00-03:00` (1 hour earlier)

**After DST End (Fall Back):**
- Maintenance: `sun:03:00-sun:04:00` (1 hour later)
- Backup: `04:00-05:00` (1 hour later)

### Verification Steps

1. **Check RDS Windows**: Verify maintenance and backup windows changed
```bash
aws rds describe-db-instances \
  --db-instance-identifier <instance-id> \
  --query 'DBInstances[0].[PreferredMaintenanceWindow,PreferredBackupWindow]'
```

2. **Check DST Tags**: Verify dst tag was updated
```bash
aws rds list-tags-for-resource \
  --resource-name <instance-arn> \
  --query 'TagList[?Key==`dst`]'
```

3. **Check CloudWatch Logs**: Review execution logs
```bash
aws logs describe-log-streams \
  --log-group-name "/aws/lambda/<master-stack-name>-function" \
  --order-by LastEventTime --descending --max-items 1
```

### Testing Scenarios

#### Duplicate Prevention Test
Run the same DST operation twice to verify duplicate prevention:
```bash
# First run - should process
aws lambda invoke --function-name <master-stack-name>-function --payload '{"dst": "true"}' response1.json

# Second run - should skip (duplicate prevention)
aws lambda invoke --function-name <master-stack-name>-function --payload '{"dst": "true"}' response2.json
```

#### Tag Filtering Test
- Create RDS instances with and without required tags
- Verify only tagged resources are processed
- Check logs for "Custom tags not matched" messages

#### Multi-Region Test
- Configure `REGIONS_LIST` with multiple regions
- Create RDS instances in different regions
- Verify processing across all specified regions

### Error Testing

#### Invalid Parameter Test
```bash
aws lambda invoke \
  --function-name <master-stack-name>-function \
  --payload '{"dst": "invalid"}' \
  response-error.json
```
**Expected**: `{"statusCode": 500, "message": "Invalid dst parameter. Must be 'true' or 'false'"}`

### Troubleshooting

#### Common Issues
- **No resources processed**: Check tag filtering configuration
- **Permission errors**: Verify cross-account IAM roles
- **Timeout errors**: Check Lambda timeout settings for large deployments

#### Log Analysis
Check CloudWatch logs for detailed execution information:
- Resource discovery and filtering
- Time window calculations
- RDS modification results
- Error messages and stack traces

For comprehensive testing procedures, see [TESTING.md](TESTING.md).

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
aws cloudformation delete-stack --stack-name <master-stack-name>
aws cloudformation delete-stack --stack-name <account-stack-name>
```

## Security

This solution implements several security best practices:

- **Encryption**: All data is encrypted in transit and at rest using AWS KMS
- **Least Privilege**: IAM roles follow the principle of least privilege
- **Cross-Account Access**: Uses IAM roles for secure cross-account operations
- **Resource Isolation**: Lambda function has reserved concurrency limits
- **Monitoring**: CloudWatch alarms and SNS notifications for operational visibility

### Security Considerations

- Review and customize IAM policies based on your security requirements
- Consider using AWS Organizations SCPs for additional guardrails
- Regularly rotate KMS keys and review access patterns
- Monitor CloudTrail logs for API activity

## Contributing

See [CONTRIBUTING](CONTRIBUTING.md) for more information.

## License

This library is licensed under the MIT-0 License. See the [LICENSE](LICENSE) file.