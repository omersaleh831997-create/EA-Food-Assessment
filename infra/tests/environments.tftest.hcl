mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b"] }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_db_instance" {
    defaults = {
      address            = "mock-db.example.invalid"
      master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:mock-AbCdEf", secret_status = "active", kms_key_id = "mock" }]
    }
  }
}
variables {
  domain_name           = "mock.example.invalid"
  certificate_arn       = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
  github_repository     = "example/assessment-test"
  state_bucket_name     = "mock-state-bucket"
  environment           = "staging"
  vpc_cidr              = "10.20.0.0/16"
  nat_per_az            = false
  task_count            = 1
  db_multi_az           = false
  db_instance_class     = "db.t4g.micro"
  backup_retention_days = 7
  deletion_protection   = false
  log_retention_days    = 14
}
run "staging" {
  command = plan
  assert {
    condition     = length(aws_nat_gateway.main) == 1 && length(aws_subnet.app) == 2 && length(aws_subnet.db) == 2 && length(aws_subnet.public) == 2
    error_message = "Staging must use six subnets across two AZs and a single NAT."
  }
  assert {
    condition     = !aws_db_instance.orders.publicly_accessible && aws_db_instance.orders.storage_encrypted && !aws_db_instance.orders.multi_az && aws_db_instance.orders.backup_retention_period == 7 && aws_db_instance.orders.manage_master_user_password
    error_message = "Staging RDS security or backup regression."
  }
  assert {
    condition     = alltrue([for s in aws_ecs_service.app : !s.network_configuration[0].assign_public_ip && s.desired_count == 0 && s.deployment_circuit_breaker[0].rollback])
    error_message = "Bootstrap services must be private, zero-sized and rollback enabled."
  }
  assert {
    condition     = alltrue([for t in aws_lb_target_group.app : t.target_type == "ip" && t.health_check[0].path == "/health"])
    error_message = "Fargate target groups require IP targets and /health."
  }
  assert {
    condition     = alltrue([for repo in aws_ecr_repository.app : repo.image_tag_mutability == "IMMUTABLE"])
    error_message = "Release tags must be immutable."
  }
}
run "production" {
  command = plan
  variables {
    environment           = "production"
    vpc_cidr              = "10.30.0.0/16"
    nat_per_az            = true
    task_count            = 2
    db_multi_az           = true
    db_instance_class     = "db.t4g.small"
    backup_retention_days = 14
    deletion_protection   = true
    log_retention_days    = 30
    enable_services       = true
  }
  assert {
    condition     = length(aws_nat_gateway.main) == 2 && aws_db_instance.orders.multi_az && aws_db_instance.orders.deletion_protection && aws_db_instance.orders.backup_retention_period == 14
    error_message = "Production needs redundant NAT, Multi-AZ and protected 14-day backups."
  }
  assert {
    condition     = alltrue([for s in aws_ecs_service.app : s.desired_count == 2 && !s.network_configuration[0].assign_public_ip && s.availability_zone_rebalancing == "ENABLED"])
    error_message = "Production needs two private tasks with AZ rebalancing."
  }
}
run "reject_unsafe_production" {
  command = plan
  variables { environment = "production" }
  expect_failures = [aws_db_instance.orders]
}
