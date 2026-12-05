# Every monitor is one entry of local.monitors, created by one for_each. The thresholds and windows
# below are the tuned defaults; each comment says why a window is what it is.

locals {
  tags = distinct(concat(["managed-by:terraform", "env:${var.env}"], var.tags))

  runbook = { for k, v in local.anchor : k => var.runbook_url == null ? "" : "${var.runbook_url}#${v}" }
  anchor = {
    ecs_memory = "ecs-memory", ecs_cpu = "ecs-cpu", ecs_down = "ecs-no-running-tasks", ecs_pending = "ecs-pending",
    oom        = "container-oom", alb_5xx = "alb-5xx", alb_unhealthy = "alb-unhealthy-targets", alb_latency = "alb-latency",
    rds        = "rds", sqs_dlq = "sqs-dead-letter-queue", sqs_age = "sqs-queue-age", lambda = "lambda", redis = "redis",
  }

  # Optional inputs become lists of zero or one, so every block below is a for expression: a
  # conditional between {} and a populated object would have two different types.
  ecs_list = var.ecs == null ? [] : [var.ecs]

  ecs = merge([for e in local.ecs_list : {
    ecs_memory = {
      title    = "ECS service memory high"
      query    = "avg(last_10m):avg:aws.ecs.service.memory_utilization{${local.ecs_filter}} by {servicename} > ${e.memory_critical}"
      warning  = e.memory_warning
      critical = e.memory_critical
      subject  = "{{servicename.name}}"
      runbook  = local.runbook.ecs_memory
    }
    # 30 minutes, not 10: short bursts that autoscaling absorbs are not worth a message.
    # The recovery threshold keeps a service hovering at the line from flapping.
    ecs_cpu = {
      title             = "ECS service CPU high (30 min average)"
      query             = "avg(last_30m):avg:aws.ecs.service.cpuutilization{${local.ecs_filter}} by {servicename} > ${e.cpu_critical}"
      critical          = e.cpu_critical
      critical_recovery = e.cpu_recovery
      subject           = "{{servicename.name}}"
      runbook           = local.runbook.ecs_cpu
    }
    # A service with no running task is an outage: page, and page again until someone acts.
    ecs_no_running_tasks = {
      title    = "ECS service has no running tasks"
      query    = "min(last_5m):avg:aws.ecs.service.running{${local.ecs_filter}} by {servicename} < 1"
      critical = 1
      subject  = "{{servicename.name}}"
      urgent   = true
      renotify = e.down_renotify_minutes
      runbook  = local.runbook.ecs_down
    }
    # Pending for 10 minutes means the scheduler can't place the task: the cluster is out of
    # CPU, memory or IPs, or the image can't be pulled.
    ecs_tasks_pending = {
      title    = "ECS tasks stuck pending"
      query    = "min(last_10m):max:aws.ecs.service.pending{${local.ecs_filter}} by {servicename} > 0"
      critical = 0
      subject  = "{{servicename.name}}"
      runbook  = local.runbook.ecs_pending
    }
  }]...)

  ecs_filter = join(",", concat(
    [for e in local.ecs_list : "clustername:${e.cluster}"],
    flatten([for e in local.ecs_list : [for s in e.exclude_services : "!servicename:${s}"]]),
  ))

  oom = { for f in compact([var.container_oom_filter]) : "container_oom_killed" => {
    title    = "Container OOM-killed"
    query    = "sum(last_5m):sum:container.memory.oom_events{${f}} by {ecs_service} > 0"
    critical = 0
    subject  = "{{ecs_service.name}}"
    runbook  = local.runbook.oom
  } }

  alb = merge([for k, a in var.albs : {
    "alb_${k}_elb_5xx" = {
      title    = "ALB ${k}: 5xx from the load balancer"
      query    = "sum(last_5m):sum:aws.applicationelb.httpcode_elb_5xx{loadbalancer:${a.load_balancer}}.as_count() > ${a.elb_5xx_5m}"
      critical = a.elb_5xx_5m
      urgent   = true
      runbook  = local.runbook.alb_5xx
    }
    "alb_${k}_target_5xx" = {
      title    = "ALB ${k}: 5xx from the targets"
      query    = "sum(last_5m):sum:aws.applicationelb.httpcode_target_5xx{loadbalancer:${a.load_balancer}}.as_count() > ${a.target_5xx_5m}"
      critical = a.target_5xx_5m
      runbook  = local.runbook.alb_5xx
    }
    "alb_${k}_unhealthy_targets" = {
      title    = "ALB ${k}: unhealthy targets"
      query    = "min(last_10m):min:aws.applicationelb.un_healthy_host_count{loadbalancer:${a.load_balancer}} by {targetgroup} > 0"
      critical = 0
      subject  = "{{targetgroup.name}}"
      runbook  = local.runbook.alb_unhealthy
    }
    # Half of the latency composite below: p95 over 30 minutes, by target group.
    "alb_${k}_latency_part" = {
      title    = "ALB ${k}: p95 latency (part of a composite)"
      query    = "avg(last_30m):avg:aws.applicationelb.target_response_time.p95{${join(",", concat(["loadbalancer:${a.load_balancer}"], [for t in a.exclude_target_groups : "!targetgroup:${t}"]))}} by {targetgroup} > ${a.p95_seconds}"
      critical = a.p95_seconds
      part     = true
    }
    # The other half: enough traffic for a p95 to mean something. On an idle target group, one
    # slow request is the p95, and that isn't an incident.
    "alb_${k}_busy_part" = {
      title    = "ALB ${k}: served ${a.min_requests_30m}+ requests in 30m (part of a composite)"
      query    = "sum(last_30m):sum:aws.applicationelb.request_count{${join(",", concat(["loadbalancer:${a.load_balancer}"], [for t in a.exclude_target_groups : "!targetgroup:${t}"]))}} by {targetgroup}.as_count() >= ${a.min_requests_30m}"
      critical = a.min_requests_30m
      part     = true
    }
  }]...)

  rds = merge([for k, d in var.rds : merge({
    "rds_${k}_cpu" = {
      title    = "RDS ${k}: CPU high"
      query    = "avg(last_15m):avg:aws.rds.cpuutilization{dbinstanceidentifier:${d.identifier}} by {dbinstanceidentifier} > ${d.cpu_critical}"
      critical = d.cpu_critical
      subject  = "{{dbinstanceidentifier.name}}"
      runbook  = local.runbook.rds
    }
    "rds_${k}_connections" = {
      title    = "RDS ${k}: connections high"
      query    = "avg(last_10m):avg:aws.rds.database_connections{dbinstanceidentifier:${d.identifier}} by {dbinstanceidentifier} > ${d.connections_critical}"
      warning  = floor(d.connections_critical * 0.8)
      critical = d.connections_critical
      subject  = "{{dbinstanceidentifier.name}}"
      runbook  = local.runbook.rds
    }
    "rds_${k}_freeable_memory" = {
      title    = "RDS ${k}: freeable memory low"
      query    = "avg(last_10m):avg:aws.rds.freeable_memory{dbinstanceidentifier:${d.identifier}} by {dbinstanceidentifier} < ${d.freeable_memory_bytes}"
      critical = d.freeable_memory_bytes
      subject  = "{{dbinstanceidentifier.name}}"
      runbook  = local.runbook.rds
    }
    "rds_${k}_read_latency" = {
      title    = "RDS ${k}: read latency high"
      query    = "avg(last_10m):avg:aws.rds.read_latency{dbinstanceidentifier:${d.identifier}} by {dbinstanceidentifier} > ${d.latency_seconds}"
      critical = d.latency_seconds
      subject  = "{{dbinstanceidentifier.name}}"
      runbook  = local.runbook.rds
    }
    "rds_${k}_write_latency" = {
      title    = "RDS ${k}: write latency high"
      query    = "avg(last_10m):avg:aws.rds.write_latency{dbinstanceidentifier:${d.identifier}} by {dbinstanceidentifier} > ${d.latency_seconds}"
      critical = d.latency_seconds
      subject  = "{{dbinstanceidentifier.name}}"
      runbook  = local.runbook.rds
    }
    }, { for b in(d.free_storage_bytes > 0 ? [d.free_storage_bytes] : []) : "rds_${k}_free_storage" => {
      title    = "RDS ${k}: free storage low"
      query    = "avg(last_15m):avg:aws.rds.free_storage_space{dbinstanceidentifier:${d.identifier}} by {dbinstanceidentifier} < ${b}"
      critical = b
      subject  = "{{dbinstanceidentifier.name}}"
      urgent   = true
      runbook  = local.runbook.rds
  } })]...)

  sqs = merge(
    # Any message in a dead-letter queue is work that failed for good. It alerts once and stays
    # quiet until the queue is empty: repeating it every hour helps nobody.
    { for p in compact([var.sqs.dlq_pattern]) : "sqs_dead_letter_queue" => {
      title    = "Messages in a dead-letter queue"
      query    = "max(last_5m):max:aws.sqs.approximate_number_of_messages_visible{${join(",", concat(["queuename:${p}"], [for q in var.sqs.dlq_exclude : "!queuename:${q}"]))}} by {queuename} > 0"
      critical = 0
      subject  = "{{queuename.name}}"
      runbook  = local.runbook.sqs_dlq
    } },
    { for k, q in var.sqs.queues : "sqs_${k}_age" => {
      title    = "SQS ${k}: oldest message waiting too long"
      query    = "avg(last_10m):avg:aws.sqs.approximate_age_of_oldest_message{queuename:${q.name}} > ${q.max_age_seconds}"
      critical = q.max_age_seconds
      runbook  = local.runbook.sqs_age
    } },
  )

  lambda = merge([for k, f in var.lambdas : merge({
    "lambda_${k}_errors" = {
      title    = "Lambda ${k}: errors"
      query    = "sum(last_5m):sum:aws.lambda.errors{functionname:${f.function_name}}.as_count() > ${f.errors_5m}"
      critical = f.errors_5m
      runbook  = local.runbook.lambda
    }
    "lambda_${k}_throttles" = {
      title    = "Lambda ${k}: throttled"
      query    = "sum(last_5m):sum:aws.lambda.throttles{functionname:${f.function_name}}.as_count() > 0"
      critical = 0
      runbook  = local.runbook.lambda
    }
    # p95 at 90% of the timeout: the slow tail is about to start timing out.
    "lambda_${k}_duration" = {
      title    = "Lambda ${k}: p95 duration near the timeout"
      query    = "avg(last_15m):avg:aws.lambda.duration.p95{functionname:${f.function_name}} > ${f.timeout_seconds * 900}"
      critical = f.timeout_seconds * 900
      runbook  = local.runbook.lambda
    }
    }, { for c in(f.max_concurrency == null ? [] : [floor(f.max_concurrency * 0.9)]) : "lambda_${k}_concurrency" => {
      title    = "Lambda ${k}: concurrency near its cap"
      query    = "avg(last_10m):avg:aws.lambda.concurrent_executions{functionname:${f.function_name}} > ${c}"
      critical = c
      runbook  = local.runbook.lambda
  } })]...)

  redis = merge([for k, r in var.redis : {
    # Redis runs commands on one thread: engine CPU, not host CPU, is what saturates.
    "redis_${k}_engine_cpu" = {
      title    = "Redis ${k}: engine CPU high"
      query    = "avg(last_10m):avg:aws.elasticache.engine_cpuutilization{cacheclusterid:${r.cluster_id}} > 90"
      critical = 90
      runbook  = local.runbook.redis
    }
    "redis_${k}_memory" = {
      title    = "Redis ${k}: memory high"
      query    = "avg(last_10m):avg:aws.elasticache.database_memory_usage_percentage{cacheclusterid:${r.cluster_id}} > ${r.memory_percent}"
      critical = r.memory_percent
      runbook  = local.runbook.redis
    }
    "redis_${k}_evictions" = {
      title    = "Redis ${k}: evicting keys"
      query    = "sum(last_10m):sum:aws.elasticache.evictions{cacheclusterid:${r.cluster_id}}.as_count() > ${r.evictions_10m}"
      critical = r.evictions_10m
      runbook  = local.runbook.redis
    }
  }]...)

  monitors = merge(local.ecs, local.oom, local.alb, local.rds, local.sqs, local.lambda, local.redis)
}

resource "datadog_monitor" "this" {
  for_each = local.monitors

  name  = "[${var.env}] ${each.value.title}"
  type  = "query alert"
  query = each.value.query
  # A part of a composite notifies nobody: the composite does.
  message = try(each.value.part, false) ? "Part of a composite monitor; it notifies nobody itself." : templatefile("${path.module}/message.tftpl", {
    title           = each.value.title
    subject         = try(" on `${each.value.subject}`", "")
    urgent          = try(each.value.urgent, false)
    warning_handles = try(each.value.warning, null) == null ? "" : var.notify.warning
    alert_handles   = try(each.value.urgent, false) ? var.notify.urgent : var.notify.alert
    description     = ""
    runbook         = try(each.value.runbook, "")
  })

  monitor_thresholds {
    critical          = each.value.critical
    warning           = try(each.value.warning, null)
    critical_recovery = try(each.value.critical_recovery, null)
  }

  priority             = try(each.value.part, false) ? 5 : (try(each.value.urgent, false) ? 1 : 2)
  renotify_interval    = try(each.value.renotify, null)
  renotify_occurrences = try(each.value.renotify, null) == null ? null : 24
  renotify_statuses    = try(each.value.renotify, null) == null ? null : ["alert"]

  notify_no_data      = false
  require_full_window = false
  new_group_delay     = 120
  evaluation_delay    = var.evaluation_delay
  include_tags        = true
  tags                = concat(local.tags, try(each.value.part, false) ? ["part-of-composite"] : [])
}

# The latency alert proper: slow AND busy, for the same target group.
resource "datadog_monitor" "alb_latency" {
  for_each = var.albs

  name  = "[${var.env}] ALB ${each.key}: p95 latency high"
  type  = "composite"
  query = "${datadog_monitor.this["alb_${each.key}_latency_part"].id} && ${datadog_monitor.this["alb_${each.key}_busy_part"].id}"
  message = templatefile("${path.module}/message.tftpl", {
    title           = "ALB ${each.key}: p95 latency above ${each.value.p95_seconds}s for 30 minutes"
    subject         = ""
    urgent          = false
    warning_handles = ""
    alert_handles   = var.notify.alert
    description     = "Only target groups that served ${each.value.min_requests_30m} or more requests in the window count."
    runbook         = try(local.runbook.alb_latency, "")
  })

  priority     = 2
  include_tags = true
  tags         = local.tags
}
