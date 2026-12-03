data "aws_iam_policy_document" "ecs_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:ecs:${var.aws_region}:${local.account}:*"]
    }
  }
}
resource "aws_iam_role" "execution" {
  for_each           = local.services
  name               = "${local.name}-${each.key}-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_trust.json
}
resource "aws_iam_role_policy" "execution" {
  for_each = local.services
  role     = aws_iam_role.execution[each.key].id
  policy = jsonencode({ Version = "2012-10-17", Statement = concat([
    { Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
    { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage"], Resource = aws_ecr_repository.app[each.key].arn },
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.app[each.key].arn}:*" }
    ], each.key == "orders-api" ? [
    { Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = local.db_secret }
  ] : []) })
}
resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  # AWS uses its trusted CA store for GitHub; retained for provider compatibility.
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}
data "aws_iam_policy_document" "deploy_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:environment:${var.environment}"]
    }
  }
}
resource "aws_iam_role" "deploy" {
  name               = "${local.name}-github-deploy"
  assume_role_policy = data.aws_iam_policy_document.deploy_trust.json
  depends_on         = [aws_iam_openid_connect_provider.github]
}
resource "aws_iam_role_policy" "deploy" {
  role = aws_iam_role.deploy.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["ecr:GetAuthorizationToken", "ecs:RegisterTaskDefinition"], Resource = "*" },
    { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage", "ecr:DescribeImages", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage"], Resource = [for v in aws_ecr_repository.app : v.arn] },
    { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage", "ecr:DescribeImages"], Resource = [for k in keys(local.services) : "arn:aws:ecr:${var.aws_region}:${local.account}:repository/ea-food-staging/${k}"] },
    { Effect = "Allow", Action = ["ecs:DescribeTaskDefinition"], Resource = "*" },
    { Effect = "Allow", Action = ["ecs:DescribeServices", "ecs:UpdateService"], Resource = [for k in keys(local.services) : "arn:aws:ecs:${var.aws_region}:${local.account}:service/${local.name}/${local.name}-${k}"] },
    { Effect = "Allow", Action = ["ecs:RunTask"], Resource = "arn:aws:ecs:${var.aws_region}:${local.account}:task-definition/${local.name}-orders-api:*", Condition = { ArnEquals = { "ecs:cluster" = aws_ecs_cluster.main.arn } } },
    { Effect = "Allow", Action = ["ecs:DescribeTasks", "ecs:StopTask"], Resource = "arn:aws:ecs:${var.aws_region}:${local.account}:task/${local.name}/*" },
    { Effect = "Allow", Action = ["iam:PassRole"], Resource = [for v in aws_iam_role.execution : v.arn], Condition = { StringEquals = { "iam:PassedToService" = "ecs-tasks.amazonaws.com" } } },
    { Effect = "Allow", Action = ["ssm:GetParameter"], Resource = aws_ssm_parameter.deployment.arn }
  ] })
}
resource "aws_ssm_parameter" "deployment" {
  name        = "/${local.name}/deployment"
  type        = "String"
  description = "Non-secret deployment configuration; Terraform owns template revisions"
  value = jsonencode({
    cluster    = aws_ecs_cluster.main.name
    task_count = var.task_count
    base_url   = "https://${var.domain_name}"
    templates  = { for k, v in aws_ecs_task_definition.app : k => v.arn }
  })
}
data "aws_iam_policy_document" "plan_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:environment:terraform-plan-${var.environment}"]
    }
  }
}
resource "aws_iam_role" "plan" {
  name               = "${local.name}-github-plan"
  assume_role_policy = data.aws_iam_policy_document.plan_trust.json
  depends_on         = [aws_iam_openid_connect_provider.github]
}
resource "aws_iam_role_policy" "plan" {
  role = aws_iam_role.plan.id
  # Describe/List APIs below do not consistently support resource-level scoping.
  # Provider refresh uses DescribeParameters for metadata; AWS cannot scope it
  # to a parameter ARN. GetParameter remains restricted to deployment config.
  # No GetSecretValue, write, PassRole, RunTask, or infrastructure apply rights.
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["ec2:Describe*", "elasticloadbalancing:Describe*", "rds:Describe*", "rds:ListTagsForResource", "ecs:DescribeClusters", "ecs:DescribeServices", "ecs:DescribeTaskDefinition", "ecs:ListTagsForResource", "cloudwatch:DescribeAlarms", "cloudwatch:ListTagsForResource", "logs:DescribeLogGroups", "ssm:DescribeParameters"], Resource = "*" },
    { Effect = "Allow", Action = ["logs:ListTagsForResource"], Resource = [for v in aws_cloudwatch_log_group.app : v.arn] },
    { Effect = "Allow", Action = ["ecr:DescribeRepositories", "ecr:GetLifecyclePolicy", "ecr:ListTagsForResource"], Resource = [for v in aws_ecr_repository.app : v.arn] },
    { Effect = "Allow", Action = ["iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies"], Resource = "arn:aws:iam::${local.account}:role/${local.name}-*" },
    { Effect = "Allow", Action = ["iam:GetOpenIDConnectProvider"], Resource = local.oidc_arn },
    { Effect = "Allow", Action = ["ssm:GetParameter", "ssm:ListTagsForResource"], Resource = aws_ssm_parameter.deployment.arn },
    { Effect = "Allow", Action = ["s3:ListBucket"], Resource = "arn:aws:s3:::${var.state_bucket_name}", Condition = { StringLike = { "s3:prefix" = ["ea-food/${var.environment}/*"] } } },
    { Effect = "Allow", Action = ["s3:GetObject"], Resource = "arn:aws:s3:::${var.state_bucket_name}/ea-food/${var.environment}/terraform.tfstate" }
  ] })
}
