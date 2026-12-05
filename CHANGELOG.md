# Changelog

## v0.1.0 — 2026-12-06

First release.

- `modules/aws-monitors`: about 30 tuned Datadog monitors generated from what you list. It covers ECS services (memory, sustained CPU, no running tasks with re-paging, pending tasks), container OOM kills, ALBs (5xx from the load balancer and the targets, unhealthy targets, a p95 latency composite gated on traffic), RDS, SQS dead-letter queues and queue age, Lambda (errors, throttles, duration near the timeout, concurrency near the cap) and ElastiCache.
- `modules/synthetics`: HTTP checks with status and response-time assertions, and one certificate-expiry test per host.
- `modules/security`: GuardDuty findings, one notification per finding; "logging stopped" watchdogs; your own security log searches.
- One message template, with routing by severity (warning, alert, urgent) and runbook links; `RUNBOOK.md` has a section per monitor family.
- 13 `terraform test` runs against a mocked Datadog provider; TFLint, Trivy secret scan, actionlint, and a runbook anchor check in CI.
