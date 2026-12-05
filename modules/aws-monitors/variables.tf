variable "env" {
  description = "Environment name, used in monitor names and as the env tag (e.g. prod)."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]*$", var.env))
    error_message = "env must be lower-case letters, digits and dashes."
  }
}

variable "notify" {
  description = "Who hears about what. warning: the noisy channel, nobody paged. alert: a person should look today. urgent: page now. Each is one or more space-separated Datadog handles (@slack-…, @pagerduty-…, @team-…, @user@example.com)."
  type = object({
    warning = string
    alert   = string
    urgent  = string
  })

  validation {
    condition = alltrue([
      for h in [var.notify.warning, var.notify.alert, var.notify.urgent] :
      length(trimspace(h)) > 0 && alltrue([for t in split(" ", trimspace(h)) : can(regex("^@[A-Za-z0-9._@-]+$", t)) if t != ""])
    ])
    error_message = "Each notify value must be one or more space-separated @handles."
  }
}

variable "runbook_url" {
  description = "Base URL of your runbook; each monitor links to <runbook_url>#<anchor>. Null leaves the link out. The repo's RUNBOOK.md has an anchor for every monitor."
  type        = string
  default     = null
}

variable "tags" {
  description = "Extra tags on every monitor (team:…, service:…)."
  type        = list(string)
  default     = []
}

variable "evaluation_delay" {
  description = "Seconds to wait before evaluating AWS metrics. 0 with CloudWatch Metric Streams; about 900 with the integration's API polling, whose datapoints arrive late (without it, monitors evaluate gaps and flap)."
  type        = number
  default     = 0
}

variable "ecs" {
  description = "One ECS cluster's services, monitored as groups by servicename. exclude_services: services that are meant to run zero tasks (scaled to 0 on purpose, daemons)."
  type = object({
    cluster               = string
    exclude_services      = optional(list(string), [])
    memory_warning        = optional(number, 80)
    memory_critical       = optional(number, 90)
    cpu_critical          = optional(number, 90)
    cpu_recovery          = optional(number, 80)
    down_renotify_minutes = optional(number, 60)
  })
  default = null
}

variable "container_oom_filter" {
  description = "Tag filter for the container OOM-kill monitor (needs the Datadog agent on the hosts or as a sidecar), e.g. \"env:prod\". Null: no monitor."
  type        = string
  default     = null
}

variable "albs" {
  description = "Application load balancers, keyed by a short name. load_balancer is the CloudWatch dimension: app/<name>/<id>."
  type = map(object({
    load_balancer         = string
    elb_5xx_5m            = optional(number, 50)
    target_5xx_5m         = optional(number, 50)
    p95_seconds           = optional(number, 5)
    min_requests_30m      = optional(number, 60)
    exclude_target_groups = optional(list(string), [])
  }))
  default = {}

  validation {
    condition     = alltrue([for a in values(var.albs) : can(regex("^app/[A-Za-z0-9-]+/[0-9a-f]+$", a.load_balancer))])
    error_message = "albs[*].load_balancer must be the CloudWatch dimension app/<name>/<id>."
  }
}

variable "rds" {
  description = "Database instances, keyed by a short name. identifier may end in * to cover an Aurora writer and its readers. connections_critical depends on the instance class, so it has no default."
  type = map(object({
    identifier            = string
    connections_critical  = number
    cpu_critical          = optional(number, 85)
    freeable_memory_bytes = optional(number, 268435456)   # 256 MiB
    free_storage_bytes    = optional(number, 10737418240) # 10 GiB; Aurora grows its own storage, so set 0 there
    latency_seconds       = optional(number, 0.05)
  }))
  default = {}
}

variable "sqs" {
  description = "dlq_pattern: a queuename filter that matches every dead-letter queue (e.g. prod-*dlq*), so a new one is covered without a change. queues: work queues and the age of the oldest message, in seconds, that means they're stuck."
  type = object({
    dlq_pattern = optional(string)
    dlq_exclude = optional(list(string), [])
    queues = optional(map(object({
      name            = string
      max_age_seconds = number
    })), {})
  })
  default = {}
}

variable "lambdas" {
  description = "Lambda functions, keyed by a short name. timeout_seconds is the function's configured timeout: the duration monitor fires at 90% of it."
  type = map(object({
    function_name   = string
    timeout_seconds = number
    errors_5m       = optional(number, 5)
    max_concurrency = optional(number)
  }))
  default = {}
}

variable "redis" {
  description = "ElastiCache Redis or Valkey nodes, keyed by a short name."
  type = map(object({
    cluster_id     = string
    memory_percent = optional(number, 85)
    evictions_10m  = optional(number, 100)
  }))
  default = {}
}
