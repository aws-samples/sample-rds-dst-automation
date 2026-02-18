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
    local deploy_region=${6:-""}
    local dst_start=${7:-"0 8 ? MAR 1#2 *"}
    local dst_end=${8:-"0 8 ? NOV 1#1 *"}
    
    print_status "Deploying master stack: $stack_name"
    
    # Add region flag if specified
    local region_flag=""
    if [ -n "$deploy_region" ]; then
        region_flag="--region $deploy_region"
        print_status "Deploying to region: $deploy_region"
    fi
    
    # Escape commas in regions and tags parameters to prevent AWS CLI v2 from parsing as list
    local escaped_regions="${regions//,/\\,}"
    local escaped_tags="${tags//,/\\,}"
    
    print_status "DST Start Schedule: $dst_start"
    print_status "DST End Schedule: $dst_end"
    
    # Use individual parameter flags to avoid parsing issues
    aws cloudformation create-stack \
        --stack-name "$stack_name" \
        --template-body file://templates/DSTMaster.yaml \
        --parameters \
            "ParameterKey=LambdaS3Bucket,ParameterValue=$s3_bucket" \
            "ParameterKey=AlertEmail,ParameterValue=$alert_email" \
            "ParameterKey=Regions,ParameterValue=$escaped_regions" \
            "ParameterKey=Tags,ParameterValue=$escaped_tags" \
            "ParameterKey=DSTStartScheduleExpression,ParameterValue=$dst_start" \
            "ParameterKey=DSTEndScheduleExpression,ParameterValue=$dst_end" \
            "ParameterKey=DSTAccountRoleArns,ParameterValue=*" \
        --capabilities CAPABILITY_NAMED_IAM \
        $region_flag
    
    print_status "Waiting for stack creation to complete..."
    aws cloudformation wait stack-create-complete --stack-name "$stack_name" $region_flag
    
    if [ $? -eq 0 ]; then
        print_status "Master stack deployed successfully"
        
        # Get the Lambda execution role ARN
        local lambda_role_arn=$(aws cloudformation describe-stacks \
            --stack-name "$stack_name" \
            $region_flag \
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
        --stack-name "$stack_name" \
        --template-body file://templates/DSTAccount.yaml \
        --parameters ParameterKey=DSTMasterLambdaRoleArn,ParameterValue="$lambda_role_arn" \
        --capabilities CAPABILITY_NAMED_IAM
    
    print_status "Waiting for stack creation to complete..."
    aws cloudformation wait stack-create-complete --stack-name "$stack_name"
    
    if [ $? -eq 0 ]; then
        print_status "Account stack deployed successfully"
        
        # Get the account role ARN
        local account_role_arn=$(aws cloudformation describe-stacks \
            --stack-name "$stack_name" \
            --query 'Stacks[0].Outputs[?OutputKey==`DSTAccountRoleArn`].OutputValue' \
            --output text)
        
        print_status "Account Role ARN: $account_role_arn"
        echo "Use this ARN when updating the master stack."
    else
        print_error "Failed to deploy account stack"
        exit 1
    fi
}

# Function to update master stack with account role ARNs
update_master_stack() {
    local stack_name=$1
    local new_role_arns=$2
    local deploy_region=${3:-""}
    local append=${4:-"false"}
    
    print_status "Updating master stack: $stack_name with account role ARNs"
    
    # Add region flag if specified
    local region_flag=""
    if [ -n "$deploy_region" ]; then
        region_flag="--region $deploy_region"
        print_status "Updating stack in region: $deploy_region"
    fi
    
    # Get current parameter value if appending
    local final_role_arns="$new_role_arns"
    if [ "$append" = "true" ]; then
        print_status "Retrieving existing role ARNs from stack..."
        local current_arns=$(aws cloudformation describe-stacks \
            --stack-name "$stack_name" \
            $region_flag \
            --query 'Stacks[0].Parameters[?ParameterKey==`DSTAccountRoleArns`].ParameterValue' \
            --output text)
        
        if [ -n "$current_arns" ] && [ "$current_arns" != "*" ]; then
            final_role_arns="${current_arns},${new_role_arns}"
            print_status "Appending to existing ARNs: $current_arns"
        fi
    fi
    
    # Escape commas in account role ARNs parameter
    local escaped_role_arns="${final_role_arns//,/\\,}"
    
    print_status "Final role ARNs: $final_role_arns"
    
    aws cloudformation update-stack \
        --stack-name "$stack_name" \
        --use-previous-template \
        --parameters \
            "ParameterKey=LambdaS3Bucket,UsePreviousValue=true" \
            "ParameterKey=AlertEmail,UsePreviousValue=true" \
            "ParameterKey=Regions,UsePreviousValue=true" \
            "ParameterKey=Tags,UsePreviousValue=true" \
            "ParameterKey=DSTAccountRoleArns,ParameterValue=$escaped_role_arns" \
        --capabilities CAPABILITY_NAMED_IAM \
        $region_flag
    
    print_status "Waiting for stack update to complete..."
    aws cloudformation wait stack-update-complete --stack-name "$stack_name" $region_flag
    
    if [ $? -eq 0 ]; then
        print_status "Master stack updated successfully"
    else
        print_error "Failed to update master stack"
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
                print_error "Usage: $0 master <stack-name> <s3-bucket> <alert-email> [regions] [tags] [deploy-region] [dst-start] [dst-end]"
                exit 1
            fi
            
            create_lambda_package
            upload_to_s3 $3
            deploy_master_stack $2 $3 $4 $5 $6 $7 $8 $9
            ;;
        "account")
            if [ $# -lt 3 ]; then
                print_error "Usage: $0 account <stack-name> <lambda-role-arn>"
                exit 1
            fi
            
            deploy_account_stack $2 $3
            ;;
        "update")
            if [ $# -lt 3 ]; then
                print_error "Usage: $0 update <stack-name> <account-role-arns> [deploy-region] [--append]"
                exit 1
            fi
            
            # Check if --append flag is present and determine region
            local append="false"
            local region=""
            
            # Check 4th parameter
            if [ "$4" = "--append" ]; then
                append="true"
            elif [ -n "$4" ] && [ "$4" != "--append" ]; then
                region="$4"
            fi
            
            # Check 5th parameter
            if [ "$5" = "--append" ]; then
                append="true"
            fi
            
            update_master_stack $2 $3 "$region" $append
            ;;
        "package")
            create_lambda_package
            ;;
        *)
            echo "Usage: $0 {master|account|update|package}"
            echo ""
            echo "Commands:"
            echo "  master <stack-name> <s3-bucket> <alert-email> [regions] [tags] [deploy-region] [dst-start] [dst-end]"
            echo "    Deploy the master stack with Lambda function and EventBridge rules"
            echo "    regions: AWS regions where RDS instances are located (Lambda scans these)"
            echo "    deploy-region: AWS region where CloudFormation stack is deployed (must match S3 bucket region)"
            echo "    dst-start: Optional DST start cron expression (default: '0 8 ? MAR 1#2 *' - US/Canada)"
            echo "    dst-end: Optional DST end cron expression (default: '0 8 ? NOV 1#1 *' - US/Canada)"
            echo ""
            echo "  account <stack-name> <lambda-role-arn>"
            echo "    Deploy the account stack with cross-account IAM role"
            echo ""
            echo "  update <stack-name> <account-role-arns> [deploy-region] [--append]"
            echo "    Update the master stack with account role ARNs from step 2"
            echo "    Use --append flag to add new ARNs to existing ones (preserves old values)"
            echo ""
            echo "  package"
            echo "    Create Lambda deployment package only"
            echo ""
            echo "Examples:"
            echo "  # US/Canada (default) - uses AWS CLI default region for stack deployment"
            echo "  $0 master RDSDSTMaster my-bucket user@example.com"
            echo ""
            echo "  # Europe - deploy stack in eu-west-1, manage RDS in eu-west-1 and eu-central-1"
            echo "  $0 master RDSDSTMaster my-eu-bucket user@example.com \"eu-west-1,eu-central-1\" \"none\" \"eu-west-1\" \"0 1 ? MAR 0#5 *\" \"0 1 ? OCT 0#5 *\""
            echo ""
            echo "  # Australia - deploy stack in ap-southeast-2, manage RDS in ap-southeast-2"
            echo "  $0 master RDSDSTMaster my-au-bucket user@example.com \"ap-southeast-2\" \"none\" \"ap-southeast-2\" \"0 16 ? OCT 1#1 *\" \"0 16 ? APR 1#1 *\""
            echo ""
            echo "  $0 account RDSDSTAccount arn:aws:iam::123456789012:role/RDSDSTMaster-LambdaExecutionRole"
            echo "  $0 update RDSDSTMaster arn:aws:iam::123456789012:role/RDSDSTAccount-Role"
            echo "  $0 update RDSDSTMaster arn:aws:iam::999999999999:role/NewAccount-Role --append"
            exit 1
            ;;
    esac
    
    print_status "Deployment completed successfully!"
}

# Run main function with all arguments
main "$@"