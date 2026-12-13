terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "5.100.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "4.4.1"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.9.1"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.7.2"
    }
  }
}

# Spinifex serves EC2, IAM, STS, RDS, ECS and ELB on the AWS gateway, and S3 on
# Predastore.
provider "aws" {
  region = var.region

  endpoints {
    ec2 = var.spinifex_endpoint
    iam = var.spinifex_endpoint
    sts = var.spinifex_endpoint
    rds = var.spinifex_endpoint
    ecs = var.spinifex_endpoint
    s3  = var.predastore_endpoint

    elasticloadbalancingv2 = var.spinifex_endpoint
  }

  s3_use_path_style           = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
  skip_credentials_validation = true
}

# The ECS GPU node image for arm64: Ubuntu with the ECS agent and the NVIDIA
# container toolkit. A gb10 instance uses the host NVIDIA driver.
data "aws_ami" "ecs_gpu" {
  most_recent = true
  owners      = ["000000000000"]

  filter {
    name   = "tag:spinifex:managed-by"
    values = ["ecs"]
  }

  filter {
    name   = "tag:gpu-vendor"
    values = ["nvidia"]
  }

  filter {
    name   = "architecture"
    values = ["arm64"]
  }
}

locals {
  ca_pem  = file(var.ca_cert_path)
  s3_url  = "https://${var.predastore_host}"
  llm_url = "http://${aws_instance.llm.private_ip}:11434"
}
