# terraform-datadog-aws-monitors

[![ci](https://github.com/alidirani/terraform-datadog-aws-monitors/actions/workflows/ci.yml/badge.svg)](https://github.com/alidirani/terraform-datadog-aws-monitors/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Datadog monitors for an AWS platform, as Terraform. List your ECS cluster, load balancers,
databases, queues, functions and endpoints, and you get a tuned set of monitors with consistent
names, tags, routing and runbook links.

The thresholds and windows come from running a production platform's alerting. Some were set from a
month of real data, like the CPU window. The comments in the code say why, so you can change them
knowingly.

## What you get

| Area | Monitors | Tuned so that… |
| --- | --- | --- |
| ECS services | memory (warn 80 / alert 90), CPU, no running tasks, tasks stuck pending | CPU uses a 30-minute average with a recovery level: bursts that autoscaling absorbs don't page. A service with no tasks pages every hour until someone acts. Services meant to be at 0 are excluded |
| Containers | OOM kills | |
| Load balancers | 5xx from the ALB (pages), 5xx from the targets, unhealthy targets, p95 latency | Latency is a **composite**: slow *and* busy (60+ requests in 30 min), so an idle target group's one slow request isn't an incident |
| RDS / Aurora | CPU, connections (warning at 80% of the limit), freeable memory, free storage (pages), read and write latency | Aurora skips the storage monitor |
| SQS | dead-letter queues by pattern, oldest-message age per queue | A DLQ alerts once and stays quiet until it's empty, and a new DLQ is covered without a change |
| Lambda | errors, throttles, p95 duration at 90% of the timeout, concurrency at 90% of the cap | The duration alert comes before the timeouts do |
| ElastiCache | engine CPU (Redis is single-threaded), memory, evictions | |
| Endpoints (synthetics) | HTTP status and response time from two regions; certificate expiry per host | Retried, and a redirect fails the check; certificates alert 14 days ahead |
| Security | GuardDuty findings (one notification per finding; high ones page), "security logging stopped" watchdogs, your own log searches | A security log that goes quiet is reported, because the alerts that read it can't fire |

## Who hears about what

Every notifying monitor uses one message template and one of three routes:

```hcl
notify = {
  warning = "@slack-alerts-warning"                    # the noisy channel; nobody is paged
  alert   = "@slack-alerts"                            # someone should look today
  urgent  = "@slack-alerts-urgent @pagerduty-platform" # page now: outages, data at risk
}
```

A message says what crossed which line, on what, and links the graph and its runbook section:

```
🔴 ECS service memory high on `api`: 93.4 (alert at 90)
@slack-alerts
Graph: https://app.datadoghq.com/…
Runbook: https://github.com/acme/infrastructure/blob/main/RUNBOOK.md#ecs-memory
```

[`RUNBOOK.md`](RUNBOOK.md) has a section for every monitor family: what it means, what to check
first, what usually fixes it. CI fails if a monitor links to a section that doesn't exist.

## Use it

```hcl
module "aws" {
  source = "github.com/alidirani/terraform-datadog-aws-monitors//modules/aws-monitors?ref=v0.1.0"

  env         = "prod"
  notify      = { warning = "@slack-alerts-warning", alert = "@slack-alerts", urgent = "@pagerduty-platform" }
  runbook_url = "https://github.com/acme/infrastructure/blob/main/RUNBOOK.md"

  ecs     = { cluster = "acme-prod", exclude_services = ["datadog-agent"] }
  albs    = { public = { load_balancer = "app/acme-prod-public/0123456789abcdef" } }
  rds     = { main = { identifier = "acme-prod-main*", connections_critical = 650 } }
  sqs     = { dlq_pattern = "acme-prod-*dlq*", queues = { jobs = { name = "acme-prod-jobs", max_age_seconds = 900 } } }
  lambdas = { worker = { function_name = "acme-prod-worker", timeout_seconds = 900 } }
}
```

[`examples/complete`](examples/complete/main.tf) wires all three modules for one environment.
The Datadog provider reads `DD_API_KEY` and `DD_APP_KEY` from the environment, so no key is in a
variable, a tfvars file or the state.

Thresholds have defaults you can override per resource (`memory_critical`, `p95_seconds`,
`errors_5m`…). The exception is `connections_critical`, which depends on the instance class.
Anything you don't list creates nothing.

**AWS metric delay.** With the integration's default API polling, CloudWatch data reaches Datadog
10–15 minutes late. Set `evaluation_delay = 900` or monitors evaluate the gap and flap. With
CloudWatch Metric Streams, keep the default 0.

## Lessons built in

- **Average over the window you'd act on.** A 10-minute CPU window fired 36 times in a month,
  every time on a burst that autoscaling absorbed. A 30-minute window fires when something is actually wrong.
- **Recovery thresholds stop flapping.** With recovery at 80%, a value hovering around 90% alerts
  once instead of alerting and recovering over and over.
- **Latency needs traffic.** A p95 over three requests is noise. The composite only fires when
  the target group was busy.
- **Exclude what's meant to be at zero.** A service scaled to 0 on purpose, or a daemon, would
  otherwise page as "down" forever, and teach everyone to ignore pages.
- **Dead-letter queues alert once.** An hourly repeat of "the DLQ has messages" helps nobody.
- **Watch the watchers.** A security monitor that reads a log stream is blind when the stream
  stops; so the stream itself is monitored.
- **Quote log searches by hand.** Terraform's `format("%q")` writes `>` as `>`, so a search
  for `status:>=500` would quietly match nothing. A test pins it.

## Tests and CI

`terraform test` runs 13 times against a mocked Datadog provider, with no account or API key. The
tests check:
- the exact queries, exclusions included;
- the thresholds and derived levels (90% of a Lambda timeout, 80% of a connection limit);
- routing: who is paged and who isn't, and that the parts of a composite notify nobody;
- re-paging on outages;
- the tags on every monitor;
- certificate tests deduplicated per host;
- GuardDuty severity routing;
- unescaped special characters in log searches;
- input validation.

CI also runs `terraform fmt` and `validate` on every module and the example, TFLint, the runbook
anchor check, a Trivy secret scan and actionlint. Actions are pinned to commit SHAs.

## License

MIT. Built by [Ali Dirani](https://github.com/alidirani), DevOps / Platform Engineer. I set up
monitoring that pages for outages, not for noise.
