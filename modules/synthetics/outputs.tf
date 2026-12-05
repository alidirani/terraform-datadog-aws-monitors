output "http_test_ids" {
  description = "Public IDs of the HTTP tests, by endpoint name."
  value       = { for k, t in datadog_synthetics_test.http : k => t.id }
}

output "ssl_test_ids" {
  description = "Public IDs of the certificate tests, by host."
  value       = { for k, t in datadog_synthetics_test.ssl : k => t.id }
}
