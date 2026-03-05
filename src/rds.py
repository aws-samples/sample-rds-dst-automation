import boto3
import os
import logging
from typing import Dict, List, Optional, Union
from botocore.exceptions import ClientError
from dataclasses import dataclass

# Configure logging with structured format
logger = logging.getLogger()
logger.setLevel(logging.INFO)

@dataclass
class DSTConfig:
    """Configuration class for DST operations"""
    custom_tags: str
    regions_list: str
    sns_topic: str

    @classmethod
    def from_environment(cls) -> 'DSTConfig':
        """Create configuration from environment variables"""
        return cls(
            custom_tags=os.environ.get('TAG_LIST', 'none'),
            regions_list=os.environ.get('REGIONS_LIST', os.environ['AWS_REGION']),
            sns_topic=os.environ['TOPIC_ARN']
        )

class DSTManager:
    """Manages DST-related operations for RDS instances and clusters"""
    
    def __init__(self):
        self.config = DSTConfig.from_environment()
        self.sns = boto3.client('sns')
        self.ssm = boto3.client('ssm')
        self.sts = boto3.client('sts')

    def send_notification(self, status: str, message: str) -> None:
        """Send SNS notification about operation status"""
        try:
            self.sns.publish(
                TopicArn=self.config.sns_topic,
                Subject=f"RDS Maintenance and Backup Windows Update {status}",
                Message=message
            )
            logger.info(f"SNS notification sent successfully: {status} - {message}")
        except ClientError as e:
            logger.error(f"Failed to send SNS notification: {str(e)}")

    @staticmethod
    def compare_tags(tag_list: Dict, custom_tags: str) -> bool:
        """Compare resource tags with custom tags"""
        if custom_tags.lower() == 'none':
            return True

        resource_tags = {tag['Key'].lower(): tag['Value'].lower() 
                        for tag in tag_list['TagList']}
        
        try:
            for tag_pair in custom_tags.lower().split(','):
                key, value = tag_pair.split('=')
                if value == resource_tags.get(key):
                    return True
        except ValueError:
            logger.error("Invalid tag format. Use key1=value1,key2=value2")
            return False
        
        return False

    @staticmethod
    def calculate_new_time(time_window: str, dst: str) -> str:
        """Calculate new time based on DST change"""
        days = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat']
        
        parts = time_window.split(':')
        minutes = parts[-1]
        hours = parts[-2]
        day = parts[-3] if len(parts) > 2 else ''

        if dst == "false":
            if hours == "23":
                hours = "00"
                if day:
                    day_index = (days.index(day) + 1) % 7
                    day = days[day_index]
            else:
                hours = f"{int(hours) + 1:02d}"
        else:
            if hours == "00":
                hours = "23"
                if day:
                    day_index = (days.index(day) - 1) % 7
                    day = days[day_index]
            else:
                hours = f"{int(hours) - 1:02d}"

        return f"{day}:{hours}:{minutes}" if day else f"{hours}:{minutes}"

    def modify_db_resource(self, rds_client: boto3.client, 
                          resource_info: Dict, 
                          resource_type: str, 
                          dst: str,
                          is_cluster_member: bool = False) -> bool:
        """Modify RDS instance or cluster maintenance and backup windows"""
        try:
            identifier = (resource_info['DBInstanceIdentifier'] if resource_type == 'instance' 
                         else resource_info['DBClusterIdentifier'])
            arn = (resource_info['DBInstanceArn'] if resource_type == 'instance' 
                  else resource_info['DBClusterArn'])

            logger.info(f"Updating {resource_type}: {identifier}")

            # Get and validate tags
            tag_list = rds_client.list_tags_for_resource(ResourceName=arn)
            if not self.compare_tags(tag_list, self.config.custom_tags):
                logger.info(f"Custom tags not matched for {resource_type}: {identifier}")
                return False

            if dst in [tag['Value'] for tag in tag_list['TagList'] if tag['Key'] == 'dst']:
                logger.info(f"DST already updated for {resource_type}: {identifier}")
                return False

            # Calculate new maintenance window
            mwin = resource_info["PreferredMaintenanceWindow"]
            new_mwin = (f"{self.calculate_new_time(mwin.split('-')[0], dst)}-"
                       f"{self.calculate_new_time(mwin.split('-')[1], dst)}")

            # Prepare modification parameters
            modify_params = {
                f'DB{resource_type.capitalize()}Identifier': identifier,
                'PreferredMaintenanceWindow': new_mwin
            }

            # Only update backup window if not a cluster member instance
            # Cluster member instances inherit backup window from cluster
            if not is_cluster_member:
                bwin = resource_info["PreferredBackupWindow"]
                new_bwin = (f"{self.calculate_new_time(bwin.split('-')[0], dst)}-"
                           f"{self.calculate_new_time(bwin.split('-')[1], dst)}")
                modify_params['PreferredBackupWindow'] = new_bwin

            # Modify resource
            modify_func = (rds_client.modify_db_instance if resource_type == 'instance' 
                         else rds_client.modify_db_cluster)
            modify_func(**modify_params)

            # Update DST tag
            rds_client.add_tags_to_resource(
                ResourceName=arn,
                Tags=[{'Key': 'dst', 'Value': dst}]
            )

            logger.info(f"Successfully updated {resource_type}: {identifier}")
            return True

        except ClientError as e:
            logger.error(f"Failed to modify {resource_type}: {identifier}: {str(e)}")
            return False

    def process_account(self, credentials: Dict, region: str) -> None:
        """Process RDS resources in a specific account and region"""
        rds = boto3.client(
            'rds',
            aws_access_key_id=credentials['AccessKeyId'],
            aws_secret_access_key=credentials['SecretAccessKey'],
            aws_session_token=credentials['SessionToken'],
            region_name=region
        )

        try:
            # Process standalone instances
            instances = rds.describe_db_instances()['DBInstances']
            for instance in instances:
                if 'DBClusterIdentifier' not in instance:
                    self.modify_db_resource(rds, instance, 'instance', self.dst)

            # Process clusters
            clusters = rds.describe_db_clusters()['DBClusters']
            for cluster in clusters:
                self.modify_db_resource(rds, cluster, 'cluster', self.dst)
                
                # Process Aurora instances within the cluster
                for member in cluster.get('DBClusterMembers', []):
                    instance_id = member['DBInstanceIdentifier']
                    try:
                        instance = rds.describe_db_instances(
                            DBInstanceIdentifier=instance_id
                        )['DBInstances'][0]
                        # Pass is_cluster_member=True to skip backup window update
                        self.modify_db_resource(rds, instance, 'instance', self.dst, is_cluster_member=True)
                    except ClientError as e:
                        logger.error(f"Failed to process cluster instance {instance_id}: {str(e)}")

        except ClientError as e:
            logger.error(f"Error processing region {region}: {str(e)}")

    def process_dst_update(self, dst: str) -> bool:
        """Main function to process DST updates across accounts"""
        self.dst = dst
        try:
            # Get parameter name from environment variable, fallback to default
            param_name = os.environ.get('PARAM_NAME', 'iam_role_arns')
            role_arns = self.ssm.get_parameter(Name=param_name)['Parameter']['Value']
        except ClientError as e:
            logger.error(f"Failed to get IAM role ARNs from parameter {param_name}: {str(e)}")
            self.send_notification("failed", f"Error retrieving IAM role ARNs from parameter {param_name}")
            return False

        # Check for wildcard - indicates step 2 or step 3 not completed
        if role_arns.strip() == "*":
            error_msg = "IAM role ARNs not configured. Please update the SSM parameter 'iam_role_arns' with actual role ARNs."
            logger.error(error_msg)
            self.send_notification("failed", error_msg)
            return False
    
        for role_arn in role_arns.split(','):
            logger.info(f"Processing role: {role_arn}")
            try:
                credentials = self.sts.assume_role(
                    RoleArn=role_arn,
                    RoleSessionName="dst_update_session"
                )['Credentials']

                regions = (self.config.regions_list.split(',') 
                         if ',' in self.config.regions_list 
                         else [self.config.regions_list])

                for region in regions:
                    self.process_account(credentials, region)

            except ClientError as e:
                logger.error(f"Failed to assume role {role_arn}: {str(e)}")
                continue

        return True

def lambda_handler(event: Dict, context: Dict) -> Dict:
    """Lambda handler function"""
    try:
        dst = event.get("dst", "").lower()
        if dst not in ['false', 'true']:
            raise ValueError("Invalid dst parameter. Must be 'true' or 'false'")

        dst_manager = DSTManager()
        status = dst_manager.process_dst_update(dst)
        
        operation = 'Start' if dst == 'true' else 'End'
        if status:
            dst_manager.send_notification("completed", f"Successfully {operation}ed DST")
            return {"statusCode": 200, "message": f"Successfully {operation}ed DST"}
        else:
            dst_manager.send_notification("failed", f"Failed to {operation} DST")
            return {"statusCode": 500, "message": f"Failed to {operation} DST"}

    except Exception as e:
        logger.error(f"Unexpected error: {str(e)}")
        return {"statusCode": 500, "message": str(e)}
