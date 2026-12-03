variable "aws_region" { default = "us-east-1" }
variable "environment" {
  type = string
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "Choose staging or production."
  }
}
variable "vpc_cidr" { type = string }
variable "nat_per_az" { type = bool }
variable "task_count" { type = number }
variable "db_multi_az" { type = bool }
variable "db_instance_class" { type = string }
variable "backup_retention_days" {
  type = number
  validation {
    condition     = var.backup_retention_days >= 7 && var.backup_retention_days <= 35
    error_message = "Retention must be 7–35 days."
  }
}
variable "deletion_protection" { type = bool }
variable "log_retention_days" { type = number }
variable "domain_name" {
  type        = string
  description = "Existing DNS name for this environment; point it at the ALB."
  validation {
    condition     = length(var.domain_name) > 3 && !strcontains(var.domain_name, "/")
    error_message = "Supply a DNS hostname without a URL scheme."
  }
}
variable "certificate_arn" {
  type        = string
  description = "Issued ACM certificate in the deployment region covering domain_name."
  validation {
    condition     = can(regex("^arn:aws:acm:[a-z0-9-]+:[0-9]{12}:certificate/", var.certificate_arn))
    error_message = "Supply a real ACM certificate ARN before a live plan."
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
