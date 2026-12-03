resource "aws_cloudwatch_metric_alarm" "cpu" {
  for_each            = local.services
  alarm_name          = "${local.name}-${each.key}-cpu"
  alarm_description   = "CPU above 80 percent for five minutes"
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 5
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { ClusterName = aws_ecs_cluster.main.name, ServiceName = aws_ecs_service.app[each.key].name }
  alarm_actions       = var.alarm_actions
  ok_actions          = var.alarm_actions
}
resource "aws_cloudwatch_metric_alarm" "unhealthy" {
  for_each            = local.services
  alarm_name          = "${local.name}-${each.key}-unhealthy"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { LoadBalancer = aws_lb.main.arn_suffix, TargetGroup = aws_lb_target_group.app[each.key].arn_suffix }
  alarm_actions       = var.alarm_actions
  ok_actions          = var.alarm_actions
}
resource "aws_cloudwatch_metric_alarm" "errors" {
  alarm_name          = "${local.name}-5xx-rate"
  alarm_description   = "Target and ALB 5xx exceed 5 percent in two of three minutes"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 5
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.alarm_actions
  ok_actions          = var.alarm_actions
  metric_query {
    id = "rate"
    # Count completed target responses plus ALB server failures. RequestCount
    # would double-count some ALB failures if all ALB errors were added to it.
    expression  = "IF(outcomes>0,100*(FILL(target_errors,0)+FILL(alb_errors,0))/outcomes,0)"
    label       = "HTTP 5xx percent"
    return_data = true
  }
  metric_query {
    id          = "outcomes"
    expression  = "FILL(successes,0)+FILL(redirects,0)+FILL(client_errors,0)+FILL(target_errors,0)+FILL(alb_errors,0)"
    return_data = false
  }
  dynamic "metric_query" {
    for_each = {
      successes     = "HTTPCode_Target_2XX_Count"
      redirects     = "HTTPCode_Target_3XX_Count"
      client_errors = "HTTPCode_Target_4XX_Count"
      target_errors = "HTTPCode_Target_5XX_Count"
      alb_errors    = "HTTPCode_ELB_5XX_Count"
    }
    content {
      id          = metric_query.key
      return_data = false
      metric {
        metric_name = metric_query.value
        namespace   = "AWS/ApplicationELB"
        period      = 60
        stat        = "Sum"
        dimensions  = { LoadBalancer = aws_lb.main.arn_suffix }
      }
    }
  }
}
