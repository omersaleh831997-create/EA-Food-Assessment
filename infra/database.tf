resource "aws_db_parameter_group" "mysql" {
  name   = "${local.name}-mysql84"
  family = "mysql8.4"
  parameter {
    name  = "require_secure_transport"
    value = "1"
  }
}
resource "aws_db_instance" "orders" {
  identifier                  = "${local.name}-mysql"
  engine                      = "mysql"
  engine_version              = "8.4"
  instance_class              = var.db_instance_class
  allocated_storage           = 20
  max_allocated_storage       = 100
  storage_type                = "gp3"
  storage_encrypted           = true
  db_name                     = "orders"
  username                    = "orders_admin"
  manage_master_user_password = true
  db_subnet_group_name        = aws_db_subnet_group.main.name
  vpc_security_group_ids      = [aws_security_group.db.id]
  parameter_group_name        = aws_db_parameter_group.mysql.name
  publicly_accessible         = false
  multi_az                    = var.db_multi_az
  backup_retention_period     = var.backup_retention_days
  backup_window               = "03:00-04:00"
  maintenance_window          = "sun:04:00-sun:05:00"
  auto_minor_version_upgrade  = true
  deletion_protection         = var.deletion_protection
  skip_final_snapshot         = false
  final_snapshot_identifier   = "${local.name}-final"
  copy_tags_to_snapshot       = true
  apply_immediately           = false
  lifecycle {
    precondition {
      condition     = var.environment != "production" || (var.db_multi_az && var.deletion_protection && var.backup_retention_days >= 14 && var.task_count >= 2 && var.nat_per_az)
      error_message = "Production requires Multi-AZ, deletion protection, 14-day backups, two tasks and NAT per AZ."
    }
    precondition {
      condition     = (var.recovery_db_host == "") == (var.recovery_secret_arn == "")
      error_message = "Recovery host and secret ARN must be provided together."
    }
  }
}
