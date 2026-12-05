# One environment's monitors. The Datadog provider reads DD_API_KEY and DD_APP_KEY (and DD_HOST
# for another site, e.g. https://api.datadoghq.eu) from the environment: no keys in tfvars or state.

terraform {
  required_version = ">= 1.10"

  required_providers {
    datadog = {
      source  = "DataDog/datadog"
      version = "~> 3.81"
    }
  }
}

provider "datadog" {}

locals {
  runbook = "https://github.com/acme/infrastructure/blob/main/RUNBOOK.md"
}

module "aws" {
  source = "../../modules/aws-monitors"

  env = "prod"
  notify = {
    warning = "@slack-alerts-warning"
    alert   = "@slack-alerts"
    urgent  = "@slack-alerts-urgent @pagerduty-platform"
  }
  runbook_url          = local.runbook
  tags                 = ["team:platform"]
  container_oom_filter = "env:prod"

  ecs = {
    cluster          = "acme-prod"
    exclude_services = ["datadog-agent", "nightly-export"] # a daemon, and a service scaled to 0 between runs
  }

  albs = {
    public = { load_balancer = "app/acme-prod-public/0123456789abcdef" }
    api    = { load_balancer = "app/acme-prod-api/fedcba9876543210", p95_seconds = 2 }
  }

  rds = {
    main = { identifier = "acme-prod-main*", connections_critical = 650, free_storage_bytes = 0 } # Aurora
  }

  sqs = {
    dlq_pattern = "acme-prod-*dlq*"
    queues = {
      jobs   = { name = "acme-prod-jobs", max_age_seconds = 900 }
      emails = { name = "acme-prod-emails", max_age_seconds = 300 }
    }
  }

  lambdas = {
    worker = { function_name = "acme-prod-worker", timeout_seconds = 900, max_concurrency = 1000 }
  }

  redis = {
    cache = { cluster_id = "acme-prod-cache-001" }
  }
}

module "synthetics" {
  source = "../../modules/synthetics"

  env    = "prod"
  notify = { alert = "@slack-alerts", urgent = "@slack-alerts-urgent @pagerduty-platform" }
  endpoints = {
    app  = { url = "https://app.example.com/healthz" }
    api  = { url = "https://api.example.com/health", max_response_ms = 2000 }
    docs = { url = "https://docs.example.com/", urgent = false }
  }
}

module "security" {
  source = "../../modules/security"

  env         = "prod"
  notify      = { security = "@slack-security", urgent = "@pagerduty-security" }
  runbook_url = local.runbook
  guardduty   = {}

  logging_watch = {
    api_requests = { query = "service:api env:prod @event:request" }
  }

  log_alerts = {
    role_changed = {
      query       = "service:api env:prod @event:role_changed"
      urgent      = true
      description = "A user's role changed. Check who changed it, and that someone asked for it."
    }
    signup_burst = {
      query       = "service:api env:prod @event:signup"
      threshold   = 20
      window      = "1h"
      group_by    = "@network.client.ip"
      description = "Twenty or more signups from one address in an hour: a bot, or a promotion working."
    }
  }
}
