#!/bin/bash

# RDS DST Automation Deployment Script
# This script automates the deployment of the RDS DST solution

set -e

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Function to print colored output
print_status() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to check if AWS CLI is configured
check_aws_cli() {
    if ! command -v aws &> /dev/null; then
        print_error "AWS CLI is not installed. Please install it first."
        exit 1
    fi
    
    if ! aws sts get-caller-identity &> /dev/null; then
        print_error "AWS CLI is not configured. Please run 'aws configure' first."
        exit 1
    fi
}

# Function to create Lambda deployment package
create_lambda_package() {
    print_status "Creating Lambda deployment package..."
    
    if [ ! -d "deployment" ]; then
        mkdir deployment
    fi
    
    cd src
    zip -r ../deployment/rds-function.zip rds.py
    cd ..
    
    print_status "Lambda package created: deployment/rds-function.zip"
}

# Function to upload Lambda package to S3
upload_to_s3() {
    local bucket_name=$1
    
    print_status "Uploading Lambda package to S3 bucket: $bucket_name"
    
    aws s3 cp deployment/rds-function.zip s3://$bucket_name/rds-function.zip
    
    if [ $? -eq 0 ]; then
        print_status "Successfully uploaded to S3"
    else
        print_error "Failed to upload to S3"
        exit 1
    fi
}

# Function to deploy master stack
deploy_master_stack() {
    local stack_name=$1
    local s3_bucket=$2
    local alert_email=$3
    local regions=${4:-"us-east-1,us-east-2"}
    local tags=${5:-"none"}
    
    print_status "Deploying master stack: $stack_name"
    
    aws cloudformation create-stack \
        --stack-name $stack_name \
        --template-body file://templates/DSTMaster.yaml \
        --parameters \
            ParameterKey=LambdaS3Bucket,ParameterValue=$s3_bucket \
            ParameterKey=AlertEmail,ParameterValue=$alert_email \
            ParameterKey=Regions,ParameterValue="$regions" \
            ParameterKey=Tags,ParameterValue="$tags" \
            ParameterKey=DSTAccountRoleArns,ParameterValue="*" \
        --capabilities CAPABILITY_NAMED_IAM
    
    print_status "Waiting for stack creation to complete..."
    aws cloudformation wait stack-create-complete --stack-name $stack_name
    
    if [ $? -eq 0 ]; then
        print_status "Master stack deployed successfully"
        
        # Get the Lambda execution role ARN
        local lambda_role_arn=$(aws cloudformation describe-stacks \
            --stack-name $stack_name \
            --query 'Stacks[0].Outputs[?OutputKey==`LambdaExecutionRoleArn`].OutputValue' \
            --output text)
        
        print_status "Lambda Execution Role ARN: $lambda_role_arn"
        echo "Save this ARN for deploying account stacks in target accounts."
    else
        print_error "Failed to deploy master stack"
        exit 1
    fi
}

# Function to deploy account stack
deploy_account_stack() {
    local stack_name=$1
    local lambda_role_arn=$2
    
    print_status "Deploying account stack: $stack_name"
    
    aws cloudformation create-stack \
        --stack-name $stack_name \
        --template-body file://templates/DSTAccount.yaml \
        --parameters ParameterKey=DSTMasterLambdaRoleArn,ParameterValue=$lambda_role_arn \
        --capabilities CAPABILITY_NAMED_IAM
    
    print_status "Waiting for stack creation to complete..."
    aws cloudformation wait stack-create-complete --stack-name $stack_name
    
    if [ $? -eq 0 ]; then
        print_status "Account stack deployed successfully"
        
        # Get the account role ARN
        local account_role_arn=$(aws cloudformation describe-stacks \
            --stack-name $stack_name \
            --query 'Stacks[0].Outputs[?OutputKey==`DSTAccountRoleArn`].OutputValue' \
            --output text)
        
        print_status "Account Role ARN: $account_role_arn"
        echo "Use this ARN when updating the master stack."
    else
        print_error "Failed to deploy account stack"
        exit 1
    fi
}

# Main deployment function
main() {
    print_status "Starting RDS DST Automation deployment..."
    
    # Check prerequisites
    check_aws_cli
    
    # Parse command line arguments
    case $1 in
        "master")
            if [ $# -lt 4 ]; then
                print_error "Usage: $0 master <stack-name> <s3-bucket> <alert-email> [regions] [tags]"
                exit 1
            fi
            
            create_lambda_package
            upload_to_s3 $3
            deploy_master_stack $2 $3 $4 $5 $6
            ;;
        "account")
            if [ $# -lt 3 ]; then
                print_error "Usage: $0 account <stack-name> <lambda-role-arn>"
                exit 1
            fi
            
            deploy_account_stack $2 $3
            ;;
        "package")
            create_lambda_package
            ;;
        *)
            echo "Usage: $0 {master|account|package}"
            echo ""
            echo "Commands:"
            echo "  master <stack-name> <s3-bucket> <alert-email> [regions] [tags]"
            echo "    Deploy the master stack with Lambda function and EventBridge rules"
            echo ""
            echo "  account <stack-name> <lambda-role-arn>"
            echo "    Deploy the account stack with cross-account IAM role"
            echo ""
            echo "  package"
            echo "    Create Lambda deployment package only"
            echo ""
            echo "Examples:"
            echo "  $0 master RDSDSTMaster my-bucket user@example.com"
            echo "  $0 account RDSDSTAccount arn:aws:iam::123456789012:role/RDSDSTMaster-LambdaExecutionRole"
            exit 1
            ;;
    esac
    
    print_status "Deployment completed successfully!"
}

# Run main function with all arguments
main "$@"