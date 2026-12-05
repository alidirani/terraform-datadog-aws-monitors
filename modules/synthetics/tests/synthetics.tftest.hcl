mock_provider "datadog" {}

variables {
  env    = "prod"
  notify = { alert = "@slack-alerts", urgent = "@pagerduty-oncall" }
  endpoints = {
    app     = { url = "https://app.example.com/healthz" }
    app_api = { url = "https://app.example.com/api/health", max_response_ms = 2000 }
    docs    = { url = "https://docs.example.com/", urgent = false, ssl_days = 30 }
    legacy  = { url = "https://legacy.example.com/ping", ssl_days = 0 }
  }
}

run "tests" {
  command = plan

  assert {
    condition     = length(datadog_synthetics_test.http) == 4
    error_message = "One HTTP test per endpoint."
  }

  assert {
    condition     = toset(keys(datadog_synthetics_test.ssl)) == toset(["app.example.com", "docs.example.com"])
    error_message = "One certificate test per host, none where ssl_days = 0."
  }

  assert {
    condition     = one([for a in datadog_synthetics_test.ssl["docs.example.com"].assertion : a.target if a.type == "certificate"]) == "30"
    error_message = "The certificate test fails ssl_days before expiry."
  }

  assert {
    condition = alltrue([
      one([for a in datadog_synthetics_test.http["app_api"].assertion : a.target if a.type == "statusCode"]) == "200",
      one([for a in datadog_synthetics_test.http["app_api"].assertion : a.target if a.type == "responseTime"]) == "2000",
    ])
    error_message = "HTTP tests assert the status and the response time."
  }

  assert {
    condition     = strcontains(datadog_synthetics_test.http["app"].message, "@pagerduty-oncall") && !strcontains(datadog_synthetics_test.http["docs"].message, "@pagerduty-oncall")
    error_message = "Endpoints page unless urgent = false."
  }

  assert {
    condition     = alltrue([for t in datadog_synthetics_test.http : one(t.options_list).follow_redirects == false && one(t.options_list).min_location_failed == 1])
    error_message = "A redirect isn't a pass, and one failing location is enough (after retries)."
  }
}

run "refuses_plain_http" {
  command = plan

  variables {
    endpoints = { app = { url = "http://app.example.com/" } }
  }

  expect_failures = [var.endpoints]
}

run "refuses_an_unsupported_frequency" {
  command = plan

  variables {
    endpoints = { app = { url = "https://app.example.com/", every_seconds = 120 } }
  }

  expect_failures = [var.endpoints]
}
