resource "aws_ecs_cluster" "main" { name = local.name }
resource "aws_cloudwatch_log_group" "app" {
  for_each          = local.services
  name              = "/ecs/${local.name}/${each.key}"
  retention_in_days = var.log_retention_days
}
resource "aws_ecs_task_definition" "app" {
  for_each                 = local.services
  family                   = "${local.name}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.execution[each.key].arn
  # No application calls AWS APIs, so no task role is needed.
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }
  container_definitions = jsonencode([{
    name                   = each.key
    image                  = "${aws_ecr_repository.app[each.key].repository_url}:${var.image_tag}"
    essential              = true
    user                   = each.key == "orders-api" ? "10001:10001" : "1000:1000"
    readonlyRootFilesystem = true
    linuxParameters        = { initProcessEnabled = true }
    stopTimeout            = 30
    portMappings           = [{ containerPort = each.value, protocol = "tcp" }]
    environment = each.key == "orders-api" ? [
      { name = "DB_HOST", value = local.db_host },
      { name = "DB_NAME", value = "orders" },
      { name = "DB_SSL_CA", value = "/etc/ssl/certs/rds-ca.pem" },
      { name = "ALLOWED_HOSTS", value = "${var.domain_name},localhost,127.0.0.1" }
    ] : [{ name = "PORT", value = "3000" }]
    secrets = each.key == "orders-api" ? [
      { name = "DB_USER", valueFrom = "${local.db_secret}:username::" },
      { name = "DB_PASSWORD", valueFrom = "${local.db_secret}:password::" }
    ] : []
    logConfiguration = {
      logDriver = "awslogs"
      options   = { awslogs-group = aws_cloudwatch_log_group.app[each.key].name, awslogs-region = var.aws_region, awslogs-stream-prefix = "ecs" }
    }
  }])
  # Keep old revisions available for rollback.
  skip_destroy = true
}
resource "aws_ecs_service" "app" {
  for_each                           = local.services
  name                               = "${local.name}-${each.key}"
  cluster                            = aws_ecs_cluster.main.id
  task_definition                    = aws_ecs_task_definition.app[each.key].arn
  desired_count                      = var.enable_services ? var.task_count : 0
  launch_type                        = "FARGATE"
  platform_version                   = "1.4.0"
  availability_zone_rebalancing      = "ENABLED"
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  health_check_grace_period_seconds  = 60
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }
  network_configuration {
    subnets          = aws_subnet.app[*].id
    security_groups  = [aws_security_group.app[each.key].id]
    assign_public_ip = false
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.app[each.key].arn
    container_name   = each.key
    container_port   = each.value
  }
  depends_on = [aws_lb_listener_rule.app, aws_iam_role_policy.execution]
  # Terraform owns the template and infrastructure; deployment scripts own the
  # running revision and desired count (including bootstrap zero -> live).
  lifecycle { ignore_changes = [task_definition, desired_count] }
}
