variable "aws_region" { default = "us-east-1" }
variable "environment" {
  type = string
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "Choose staging or production."
  }
}
variable "vpc_cidr" {
  type = string
  validation {
    condition = can(cidrnetmask(var.vpc_cidr)) && try(
      tonumber(split("/", var.vpc_cidr)[1]) >= 16 && tonumber(split("/", var.vpc_cidr)[1]) <= 20,
      false
    )
    error_message = "Use an IPv4 VPC CIDR with prefix /16 through /20; derived subnets add eight prefix bits."
  }
}
variable "nat_per_az" { type = bool }
variable "task_count" {
  type = number
  validation {
    condition     = var.task_count >= 1 && floor(var.task_count) == var.task_count
    error_message = "Task count must be a positive integer; use enable_services=false for bootstrap."
  }
}
variable "db_multi_az" { type = bool }
variable "db_instance_class" { type = string }
variable "backup_retention_days" {
  type = number
  validation {
    condition     = var.backup_retention_days >= 7 && var.backup_retention_days <= 35 && floor(var.backup_retention_days) == var.backup_retention_days
    error_message = "Retention must be 7–35 days."
  }
}
variable "deletion_protection" { type = bool }
variable "log_retention_days" { type = number }
variable "domain_name" {
  type        = string
  description = "Existing DNS name for this environment; point it at the ALB."
  validation {
    condition = length(var.domain_name) <= 253 && length(split(".", var.domain_name)) >= 2 && alltrue([
      for label in split(".", var.domain_name) : can(regex("^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$", label))
    ])
    error_message = "Supply one DNS hostname without a URL scheme, port, wildcard, or comma-separated hosts."
  }
}
variable "certificate_arn" {
  type        = string
  description = "Issued ACM certificate in the deployment region covering domain_name."
  validation {
    condition     = can(regex("^arn:aws:acm:${var.aws_region}:[0-9]{12}:certificate/", var.certificate_arn))
    error_message = "Supply an ACM certificate ARN in the configured AWS region before a live plan."
  }
}
variable "github_repository" {
  type        = string
  description = "Exact GitHub owner/repository."
  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "Use owner/repository."
  }
}
variable "create_oidc_provider" {
  type        = bool
  default     = false
  description = "Enable only once per account, normally staging, if no provider exists."
}
variable "image_tag" {
  type    = string
  default = "0000000000000000000000000000000000000000"
  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.image_tag))
    error_message = "Images must use a full lowercase Git commit SHA."
  }
}
variable "enable_services" {
  type        = bool
  default     = false
  description = "Bootstrap with zero tasks until images and migrations exist."
  validation {
    condition     = !var.enable_services || var.image_tag != "0000000000000000000000000000000000000000"
    error_message = "Running services require a real release SHA; the zero placeholder is only for zero-task bootstrap."
  }
}
variable "alarm_actions" {
  type        = list(string)
  default     = []
  description = "Optional existing SNS topic ARNs for alarm notifications."
}
variable "state_bucket_name" {
  type        = string
  description = "Existing encrypted S3 remote state bucket, for read-only PR plan access."
}
variable "recovery_db_host" {
  type        = string
  default     = ""
  description = "Optional restored RDS hostname for a controlled PITR cutover."
}
variable "recovery_secret_arn" {
  type        = string
  default     = ""
  description = "Optional restored RDS-managed secret ARN; never a secret value."
}
