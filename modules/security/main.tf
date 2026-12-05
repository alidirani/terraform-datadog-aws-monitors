locals {
  tags = distinct(concat(["managed-by:terraform", "env:${var.env}", "security"], var.tags))
  link = { for a in ["guardduty", "logging-stopped", "security-log-alerts"] : a => var.runbook_url == null ? "" : "\nRunbook: ${var.runbook_url}#${a}" }

  guardduty = var.guardduty == null ? [] : [var.guardduty]

  # Log searches go inside logs("..."). Only the double quote needs escaping. format("%q") would
  # also turn > < & into \u003e and the like, and Datadog would search for those literally.
  quote = { for k, v in merge(
    { for k, f in local.findings : "guardduty_${k}" => f.query },
    { for k, w in var.logging_watch : "logging_${k}" => w.query },
    { for k, a in var.log_alerts : "alert_${k}" => a.query },
  ) : k => "\"${replace(v, "\"", "\\\"")}\"" }

  # GuardDuty's own scale: 7.0-8.9 high, 4.0-6.9 medium. A high finding pages; a medium one goes
  # to the security channel.
  findings = merge([for g in local.guardduty : {
    high   = { query = "${g.filter} @detail.severity:>=7", urgent = true }
    medium = { query = "${g.filter} @detail.severity:[4 TO 6.9]", urgent = false }
  }]...)
}

resource "datadog_monitor" "guardduty" {
  for_each = local.findings

  name    = "[${var.env}] GuardDuty ${each.key} finding"
  type    = "log alert"
  query   = "logs(${local.quote["guardduty_${each.key}"]}).index(\"*\").rollup(\"count\").by(\"@detail.id\").last(\"5m\") >= 1"
  message = <<-EOT
    {{#is_alert}}:shield: *GuardDuty ${each.key} finding* {{@detail.type}} on {{@detail.resource.resourceType}}
    {{@detail.title}}
    Open the finding in the GuardDuty console before acting: it says what was seen, from where, and on which resource.${local.link.guardduty}
    ${each.value.urgent ? var.notify.urgent : var.notify.security}{{/is_alert}}
  EOT

  monitor_thresholds {
    critical = 1
  }

  enable_logs_sample = true
  notify_no_data     = false
  priority           = each.value.urgent ? 1 : 3
  include_tags       = true
  tags               = local.tags
}

resource "datadog_monitor" "logging_stopped" {
  for_each = var.logging_watch

  name    = "[${var.env}] Security logging stopped: ${each.key}"
  type    = "log alert"
  query   = "logs(${local.quote["logging_${each.key}"]}).index(\"*\").rollup(\"count\").last(\"${each.value.window}\") < 1"
  message = <<-EOT
    {{#is_alert}}:mute: *No ${each.key} logs for ${each.value.window}.* The events your security alerts read have stopped arriving, so those alerts can't fire either.
    Check the service is running, then its log shipping (agent, forwarder, index filters).${local.link["logging-stopped"]}
    ${var.notify.security}{{/is_alert}}
    {{#is_recovery}}:white_check_mark: ${each.key} logs are arriving again.{{/is_recovery}}
  EOT

  monitor_thresholds {
    critical = 1
  }

  notify_no_data = false
  priority       = 2
  include_tags   = true
  tags           = local.tags
}

resource "datadog_monitor" "log_alert" {
  for_each = var.log_alerts

  name = "[${var.env}] Security: ${each.key}"
  type = "log alert"
  query = join("", [
    "logs(${local.quote["alert_${each.key}"]}).index(\"*\").rollup(\"count\")",
    each.value.group_by == null ? "" : ".by(\"${each.value.group_by}\")",
    ".last(\"${each.value.window}\") >= ${each.value.threshold}",
  ])
  message = <<-EOT
    {{#is_alert}}:shield: *Security: ${each.key}* ({{value}} in ${each.value.window})
    ${each.value.description}${local.link["security-log-alerts"]}
    ${each.value.urgent ? var.notify.urgent : var.notify.security}{{/is_alert}}
  EOT

  monitor_thresholds {
    critical = each.value.threshold
  }

  enable_logs_sample = true
  notify_no_data     = false
  priority           = each.value.urgent ? 1 : 3
  include_tags       = true
  tags               = local.tags
}
