resource "aws_ecr_repository" "app" {
  for_each             = local.services
  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  encryption_configuration { encryption_type = "AES256" }
  image_scanning_configuration { scan_on_push = true }
}
resource "aws_ecr_lifecycle_policy" "app" {
  for_each   = local.services
  repository = aws_ecr_repository.app[each.key].name
  # All SHA-tagged releases are retained for deterministic rollback. Only
  # untagged build remnants expire; prune tagged releases after an explicit audit.
  policy = jsonencode({ rules = [{ rulePriority = 1, description = "Expire untagged images after 7 days", selection = { tagStatus = "untagged", countType = "sinceImagePushed", countUnit = "days", countNumber = 7 }, action = { type = "expire" } }] })
}
