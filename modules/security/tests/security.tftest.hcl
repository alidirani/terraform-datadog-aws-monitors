mock_provider "datadog" {}

variables {
  env         = "prod"
  notify      = { security = "@slack-security", urgent = "@pagerduty-security" }
  runbook_url = "https://github.com/acme/runbooks/blob/main/RUNBOOK.md"
  guardduty   = {}
  logging_watch = {
    api_requests = { query = "service:api env:prod @event:request" }
  }
  log_alerts = {
    privilege_change = {
      query       = "service:api @event:role_changed"
      urgent      = true
      description = "A user's role changed. Check who changed it and that it was asked for."
    }
    signup_burst = {
      query       = "service:api @event:signup"
      threshold   = 20
      window      = "1h"
      group_by    = "@network.client.ip"
      description = "Many signups from one address: a bot, or a promotion working."
    }
  }
}

run "monitors" {
  command = plan

  assert {
    condition     = datadog_monitor.guardduty["high"].query == "logs(\"source:amazon_guardduty @detail.severity:>=7\").index(\"*\").rollup(\"count\").by(\"@detail.id\").last(\"5m\") >= 1"
    error_message = "High findings: severity 7 and up, one group per finding."
  }

  assert {
    condition     = strcontains(datadog_monitor.guardduty["high"].message, "@pagerduty-security") && !strcontains(datadog_monitor.guardduty["medium"].message, "@pagerduty-security")
    error_message = "A high finding pages; a medium one goes to the channel."
  }

  assert {
    condition     = datadog_monitor.logging_stopped["api_requests"].query == "logs(\"service:api env:prod @event:request\").index(\"*\").rollup(\"count\").last(\"6h\") < 1"
    error_message = "Logging stopped means no events for the window."
  }

  assert {
    condition     = endswith(datadog_monitor.log_alert["signup_burst"].query, ".by(\"@network.client.ip\").last(\"1h\") >= 20")
    error_message = "A grouped alert counts per group."
  }

  assert {
    condition     = strcontains(datadog_monitor.log_alert["privilege_change"].message, "@pagerduty-security") && strcontains(datadog_monitor.log_alert["privilege_change"].message, "#security-log-alerts")
    error_message = "An urgent search pages and links its runbook."
  }

  assert {
    condition     = alltrue([for m in concat(values(datadog_monitor.guardduty), values(datadog_monitor.log_alert)) : m.enable_logs_sample])
    error_message = "Alerts carry sample logs, so the message shows what matched."
  }
}

run "special_characters_reach_datadog_unescaped" {
  command = plan

  variables {
    log_alerts = { errors = { query = "service:api @http.status_code:>=500 \"payment failed\"", description = "x" } }
  }

  assert {
    condition     = startswith(datadog_monitor.log_alert["errors"].query, "logs(\"service:api @http.status_code:>=500 \\\"payment failed\\\"\").index")
    error_message = "> must stay >, and a double quote is escaped once."
  }
}

run "no_guardduty" {
  command = plan

  variables {
    guardduty = null
  }

  assert {
    condition     = length(datadog_monitor.guardduty) == 0
    error_message = "guardduty = null creates no GuardDuty monitors."
  }
}

run "refuses_an_unsupported_window" {
  command = plan

  variables {
    log_alerts = { x = { query = "service:api", window = "7m", description = "x" } }
  }

  expect_failures = [var.log_alerts]
}
