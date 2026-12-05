# Plans and applies the module against a mocked Datadog provider: no account, no API keys.

mock_provider "datadog" {
  mock_resource "datadog_monitor" {
    defaults = { id = "1234" }
  }
}

variables {
  env = "prod"
  notify = {
    warning = "@slack-alerts-warning"
    alert   = "@slack-alerts"
    urgent  = "@slack-alerts-urgent @pagerduty-oncall"
  }
  runbook_url          = "https://github.com/acme/runbooks/blob/main/RUNBOOK.md"
  tags                 = ["team:platform"]
  container_oom_filter = "env:prod"
  ecs                  = { cluster = "prod", exclude_services = ["batch", "datadog-agent"] }
  albs                 = { public = { load_balancer = "app/prod-public/0123456789abcdef" } }
  rds                  = { main = { identifier = "prod-main*", connections_critical = 500 } }
  sqs = {
    dlq_pattern = "prod-*dlq*"
    dlq_exclude = ["prod-replay-dlq"]
    queues      = { jobs = { name = "prod-jobs", max_age_seconds = 900 } }
  }
  lambdas = { worker = { function_name = "prod-worker", timeout_seconds = 900, max_concurrency = 1000 } }
  redis   = { cache = { cluster_id = "prod-cache-001" } }
}

run "full_set" {
  command = apply

  assert {
    condition     = output.monitor_count == 26
    error_message = "4 ECS + 1 OOM + 5 ALB + 1 latency composite + 6 RDS + 2 SQS + 4 Lambda + 3 Redis = 26 monitors."
  }

  assert {
    condition     = datadog_monitor.this["ecs_no_running_tasks"].query == "min(last_5m):avg:aws.ecs.service.running{clustername:prod,!servicename:batch,!servicename:datadog-agent} by {servicename} < 1"
    error_message = "Excluded services must be left out of every ECS query."
  }

  assert {
    condition = alltrue([
      datadog_monitor.this["ecs_no_running_tasks"].priority == "1",
      datadog_monitor.this["ecs_no_running_tasks"].renotify_interval == 60,
      datadog_monitor.this["ecs_no_running_tasks"].renotify_occurrences == 24,
      strcontains(datadog_monitor.this["ecs_no_running_tasks"].message, "@pagerduty-oncall"),
      strcontains(datadog_monitor.this["ecs_no_running_tasks"].message, "#ecs-no-running-tasks"),
    ])
    error_message = "A service with no tasks pages, re-pages hourly for a day, and links its runbook."
  }

  assert {
    condition = alltrue([
      one(datadog_monitor.this["ecs_memory"].monitor_thresholds).warning == "80",
      one(datadog_monitor.this["ecs_memory"].monitor_thresholds).critical == "90",
      strcontains(datadog_monitor.this["ecs_memory"].message, "{{#is_warning}}"),
      strcontains(datadog_monitor.this["ecs_memory"].message, "@slack-alerts-warning"),
      !strcontains(datadog_monitor.this["ecs_memory"].message, "@pagerduty-oncall"),
    ])
    error_message = "Memory warns the warning channel at 80% and alerts (not pages) at 90%."
  }

  assert {
    condition = alltrue([
      startswith(datadog_monitor.this["ecs_cpu"].query, "avg(last_30m):"),
      one(datadog_monitor.this["ecs_cpu"].monitor_thresholds).critical_recovery == "80",
      !strcontains(datadog_monitor.this["ecs_cpu"].message, "@slack-alerts-warning"),
    ])
    error_message = "CPU is judged on 30 minutes, recovers at 80%, and has no warning level."
  }

  assert {
    condition     = datadog_monitor.alb_latency["public"].query == "1234 && 1234" && datadog_monitor.alb_latency["public"].type == "composite"
    error_message = "The latency alert is the composite of its two parts."
  }

  assert {
    condition = alltrue([for k in ["alb_public_latency_part", "alb_public_busy_part"] :
      datadog_monitor.this[k].priority == "5" && !strcontains(datadog_monitor.this[k].message, "@")
    ])
    error_message = "The parts of a composite notify nobody."
  }

  assert {
    condition     = one(datadog_monitor.this["lambda_worker_duration"].monitor_thresholds).critical == "810000" && endswith(datadog_monitor.this["lambda_worker_duration"].query, "> 810000")
    error_message = "Duration fires at 90% of a 900 s timeout: 810000 ms."
  }

  assert {
    condition     = one(datadog_monitor.this["lambda_worker_concurrency"].monitor_thresholds).critical == "900"
    error_message = "Concurrency fires at 90% of the cap."
  }

  assert {
    condition     = one(datadog_monitor.this["rds_main_connections"].monitor_thresholds).warning == "400"
    error_message = "Connections warn at 80% of the critical level."
  }

  assert {
    condition     = strcontains(datadog_monitor.this["sqs_dead_letter_queue"].query, "{queuename:prod-*dlq*,!queuename:prod-replay-dlq}") && datadog_monitor.this["sqs_dead_letter_queue"].renotify_interval == null
    error_message = "The dead-letter queue monitor covers the pattern minus exclusions, and doesn't repeat."
  }

  assert {
    condition     = alltrue([for k, m in datadog_monitor.this : contains(m.tags, "env:prod") && contains(m.tags, "team:platform") && contains(m.tags, "managed-by:terraform")])
    error_message = "Every monitor carries the standard tags."
  }

  assert {
    condition     = alltrue([for k, m in datadog_monitor.this : strcontains(m.message, "{{link_to_graph}}") if !contains(m.tags, "part-of-composite")])
    error_message = "Every notifying monitor links its graph."
  }

  assert {
    condition     = alltrue([for k, m in datadog_monitor.this : !m.notify_no_data && m.require_full_window == false])
    error_message = "AWS metrics have gaps: no-data alerts and full windows stay off."
  }
}

run "aurora_has_no_storage_monitor" {
  command = plan

  variables {
    rds = { aurora = { identifier = "prod-aurora*", connections_critical = 900, free_storage_bytes = 0 } }
  }

  assert {
    condition     = !contains(keys(datadog_monitor.this), "rds_aurora_free_storage") && contains(keys(datadog_monitor.this), "rds_aurora_cpu")
    error_message = "free_storage_bytes = 0 drops the storage monitor (Aurora grows its own storage)."
  }
}

run "nothing_listed_nothing_created" {
  command = plan

  variables {
    container_oom_filter = null
    ecs                  = null
    albs                 = {}
    rds                  = {}
    sqs                  = {}
    lambdas              = {}
    redis                = {}
  }

  assert {
    condition     = length(datadog_monitor.this) == 0 && length(datadog_monitor.alb_latency) == 0
    error_message = "Nothing listed, nothing created."
  }
}

run "no_runbook_no_link" {
  command = plan

  variables {
    runbook_url = null
  }

  assert {
    condition     = !strcontains(datadog_monitor.this["ecs_memory"].message, "Runbook:")
    error_message = "Without runbook_url the link is left out, not rendered empty."
  }
}

run "refuses_a_handle_without_at" {
  command = plan

  variables {
    notify = { warning = "slack-alerts-warning", alert = "@slack-alerts", urgent = "@pagerduty-oncall" }
  }

  expect_failures = [var.notify]
}

run "refuses_an_alb_name_that_isnt_the_dimension" {
  command = plan

  variables {
    albs = { public = { load_balancer = "prod-public" } }
  }

  expect_failures = [var.albs]
}
