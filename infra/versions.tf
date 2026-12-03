terraform {
  required_version = "~> 1.9.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = "5.100.0" }
  }
  backend "s3" {}
}
provider "aws" {
  region = var.aws_region
  default_tags {
    tags = { Project = "ea-food", Environment = var.environment, ManagedBy = "Terraform" }
  }
}
data "aws_caller_identity" "current" {}
data "aws_availability_zones" "available" { state = "available" }
locals {
  name      = "ea-food-${var.environment}"
  azs       = slice(data.aws_availability_zones.available.names, 0, 2)
  services  = { orders-api = 8000, notify-svc = 3000 }
  account   = data.aws_caller_identity.current.account_id
  oidc_arn  = "arn:aws:iam::${local.account}:oidc-provider/token.actions.githubusercontent.com"
  db_host   = var.recovery_db_host != "" ? var.recovery_db_host : aws_db_instance.orders.address
  db_secret = var.recovery_secret_arn != "" ? var.recovery_secret_arn : aws_db_instance.orders.master_user_secret[0].secret_arn
}
