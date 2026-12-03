output "cluster_name" { value = aws_ecs_cluster.main.name }
output "alb_dns_name" { value = aws_lb.main.dns_name }
output "alb_zone_id" { value = aws_lb.main.zone_id }
output "base_url" { value = "https://${var.domain_name}" }
output "ecr_repositories" { value = { for k, v in aws_ecr_repository.app : k => v.repository_url } }
output "template_task_definitions" { value = { for k, v in aws_ecs_task_definition.app : k => v.arn } }
output "deployment_role_arn" { value = aws_iam_role.deploy.arn }
output "plan_role_arn" { value = aws_iam_role.plan.arn }
output "database_identifier" { value = aws_db_instance.orders.identifier }
output "database_subnet_group" { value = aws_db_subnet_group.main.name }
output "database_security_group" { value = aws_security_group.db.id }
