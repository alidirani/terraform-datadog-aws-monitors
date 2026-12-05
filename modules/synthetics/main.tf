locals {
  tags = distinct(concat(["managed-by:terraform", "env:${var.env}"], var.tags))

  # One certificate test per host, however many endpoints share it.
  ssl_hosts = {
    for host, eps in {
      for k, e in var.endpoints : regex("^https://([^/:]+)", e.url)[0] => e... if e.ssl_days > 0
    } : host => eps[0]
  }
}

resource "datadog_synthetics_test" "http" {
  for_each = var.endpoints

  name      = "[${var.env}] ${each.key}: ${each.value.url}"
  type      = "api"
  subtype   = "http"
  status    = "live"
  locations = each.value.locations

  request_definition {
    method = "GET"
    url    = each.value.url
  }

  assertion {
    type     = "statusCode"
    operator = "is"
    target   = tostring(each.value.expect_status)
  }

  assertion {
    type     = "responseTime"
    operator = "lessThan"
    target   = tostring(each.value.max_response_ms)
  }

  options_list {
    tick_every           = each.value.every_seconds
    min_failure_duration = each.value.min_failure_minutes * 60
    min_location_failed  = 1
    follow_redirects     = false
    monitor_priority     = each.value.urgent ? 1 : 2

    retry {
      count    = 2
      interval = 30000
    }
  }

  message = <<-EOT
    {{#is_alert}}${each.value.urgent ? ":rotating_light: *URGENT*" : ":red_circle:"} *${each.key} is failing from outside*: ${each.value.url}
    Failing from: {{locations}}. Details: {{link}}
    ${each.value.urgent ? var.notify.urgent : var.notify.alert}{{/is_alert}}
    {{#is_recovery}}:white_check_mark: *${each.key}* is answering again.
    ${each.value.urgent ? var.notify.urgent : var.notify.alert}{{/is_recovery}}
  EOT

  tags = local.tags
}

resource "datadog_synthetics_test" "ssl" {
  for_each = local.ssl_hosts

  name      = "[${var.env}] Certificate: ${each.key}"
  type      = "api"
  subtype   = "ssl"
  status    = "live"
  locations = [each.value.locations[0]]

  request_definition {
    host = each.key
    port = "443"
  }

  assertion {
    type     = "certificate"
    operator = "isInMoreThan"
    target   = tostring(each.value.ssl_days)
  }

  options_list {
    tick_every         = 3600
    accept_self_signed = false
    monitor_priority   = 2
  }

  message = <<-EOT
    {{#is_alert}}:lock: *The certificate for ${each.key} expires in under ${each.value.ssl_days} days*, or doesn't verify.
    Automated renewal has failed somewhere: check the issuer (ACM, cert-manager, Let's Encrypt) before it expires.
    ${var.notify.alert}{{/is_alert}}
    {{#is_recovery}}:white_check_mark: The certificate for ${each.key} is valid again.{{/is_recovery}}
  EOT

  tags = local.tags
}
