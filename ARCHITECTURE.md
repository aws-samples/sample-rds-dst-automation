# Architecture Overview

This document provides a detailed overview of the RDS DST Automation solution architecture.

## High-Level Architecture

```
┌─────────────────────────────────────────────────────────────────────────────────┐
│                                Master Account                                    │
│                                                                                 │
│  ┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐            │
│  │   EventBridge   │    │     Lambda      │    │       SNS       │            │
│  │   DST Rules     │───▶│   Function      │───▶│   Notifications │            │
│  │                 │    │                 │    │                 │            │
│  └─────────────────┘    └─────────────────┘    └─────────────────┘            │
│                                 │                                               │
│                                 │ Assume Role                                   │
│                                 ▼                                               │
│  ┌─────────────────┐    ┌─────────────────┐                                    │
│  │       SSM       │    │       STS       │                                    │
│  │   Parameters    │    │   Assume Role   │                                    │
│  │                 │    │                 │                                    │
│  └─────────────────┘    └─────────────────┘                                    │
└─────────────────────────────────────────────────────────────────────────────────┘
                                 │
                                 │ Cross-Account Access
                                 ▼
┌─────────────────────────────────────────────────────────────────────────────────┐
│                               Target Account(s)                                 │
│                                                                                 │
│  ┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐            │
│  │   IAM Role      │    │   RDS Instance  │    │   RDS Cluster   │            │
│  │   (Assumed)     │───▶│   Updates       │    │   Updates       │            │
│  │                 │    │                 │    │                 │            │
│  └─────────────────┘    └─────────────────┘    └─────────────────┘            │
└─────────────────────────────────────────────────────────────────────────────────┘
```

## Component Details

### EventBridge Rules
- **DST Start Rule**: Triggers on second Sunday in March at 8:00 UTC
- **DST End Rule**: Triggers on first Sunday in November at 8:00 UTC
- **Payload**: Sends `{"dst": "true"}` or `{"dst": "false"}` to Lambda

### Lambda Function
- **Runtime**: Python 3.11
- **Memory**: 256 MB (configurable)
- **Timeout**: 300 seconds (configurable)
- **Concurrency**: Reserved at 5 to prevent resource exhaustion
- **Dead Letter Queue**: SQS queue for failed invocations

### Cross-Account Access
- **Master Role**: Lambda execution role with STS assume role permissions
- **Target Roles**: IAM roles in each target account with RDS permissions
- **Security**: Least privilege access with specific resource ARNs

### Data Flow

1. **Trigger**: EventBridge rule fires based on DST schedule
2. **Invocation**: Lambda function receives DST parameter
3. **Configuration**: Function reads SSM parameter for target role ARNs
4. **Authentication**: STS assumes role in each target account
5. **Discovery**: RDS client lists instances and clusters in specified regions
6. **Filtering**: Resources filtered by custom tags (if specified)
7. **Validation**: Check for existing DST tag to prevent duplicate updates
8. **Calculation**: Time windows adjusted by ±1 hour based on DST direction
9. **Update**: RDS resources modified with new maintenance/backup windows
10. **Tagging**: DST tag added to prevent future duplicate updates
11. **Notification**: SNS message sent with operation status

### Security Features

- **Encryption**: KMS keys for Lambda environment variables, SNS topics, and logs
- **Network**: No VPC configuration required (uses AWS service endpoints)
- **Monitoring**: CloudWatch alarms for function errors and failures
- **Audit**: CloudTrail logs all API calls for compliance

### Error Handling

- **Retry Logic**: Lambda automatically retries failed invocations
- **Dead Letter Queue**: Failed messages sent to SQS for investigation
- **Graceful Degradation**: Individual resource failures don't stop processing
- **Notifications**: SNS alerts for both success and failure scenarios

## Scalability Considerations

- **Multi-Region**: Supports processing resources across multiple AWS regions
- **Multi-Account**: Designed for enterprise environments with multiple accounts
- **Resource Limits**: Reserved concurrency prevents overwhelming downstream services
- **Batch Processing**: Processes all resources in a single invocation for efficiency

## Cost Optimization

- **Serverless**: Pay-per-use model with no idle costs
- **Efficient Execution**: Single Lambda invocation handles all accounts/regions
- **Minimal Resources**: Small memory footprint and short execution time
- **Scheduled Execution**: Runs only twice per year during DST transitions