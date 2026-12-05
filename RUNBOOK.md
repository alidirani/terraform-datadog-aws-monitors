# Runbook

One section per monitor family; the monitors link here by anchor. Each says what the alert means,
what to check first, and what usually fixes it. Copy it into your own repository and add what you
learn: a runbook is worth what the last incident taught.

## ecs-memory

**Means:** a service's tasks average more than 80% (warning) or 90% (alert) of their memory
reservation for 10 minutes. Near 100% the kernel kills a container (see container-oom).
**Check:** did a deploy just happen (a leak, or a bigger cache)? Is traffic higher than usual?
**Fix:** roll back a leaking deploy; otherwise raise the task's memory, or scale out if the load is
per request.

## ecs-cpu

**Means:** a service averaged more than 90% CPU over 30 minutes. Shorter bursts are normal and
autoscaling handles them; this one isn't a burst.
**Check:** is autoscaling at its maximum? A hot loop after a deploy? One task hotter than the rest
(an uneven load balancer, a stuck job)?
**Fix:** raise the autoscaling maximum, roll back, or replace the hot task.

## ecs-no-running-tasks

**Means:** a service that should be running has no running task. Users see errors. This pages,
and pages again every hour until someone acts.
**Check:** the service's events (`aws ecs describe-services`): failing health checks, an image that
can't be pulled, a task that crashes at start, no capacity.
**Fix:** roll back to the last good task definition; fix the health check or the capacity. A
service that's meant to be at 0 belongs in `exclude_services`.

## ecs-pending

**Means:** tasks have been pending for 10 minutes: the scheduler can't place them.
**Check:** cluster capacity (CPU, memory, free ENIs/IPs in the subnets), placement constraints, and
the image pull (ECR permissions, rate limits).
**Fix:** add capacity or fix the capacity provider; fix the pull.

## container-oom

**Means:** the kernel killed a container for exceeding its memory limit.
**Fix:** as ecs-memory. One OOM kill is a data point; several in a day is a bug or a limit that's
too low.

## alb-5xx

**Means:** more than 50 5xx responses in 5 minutes. From the load balancer: no healthy target,
or targets closing connections. That's an outage, so it pages. From the targets: the application
answered with errors.
**Check:** target health; the application's logs and its own error monitor; a deploy.
**Fix:** roll back; restore healthy targets.

## alb-unhealthy-targets

**Means:** a target group has had an unhealthy target for 10 minutes.
**Check:** the target's health-check path from inside the VPC; the task's logs.

## alb-latency

**Means:** a target group's p95 response time stayed above the limit for 30 minutes *while it
served real traffic* (an idle target group's single slow request isn't an incident).
**Check:** the database (rds), downstream APIs, CPU (ecs-cpu).

## rds

**Means:** the database is short of CPU, connections, memory or storage, or reads and writes
have become slow.
**Check:** Performance Insights for the top queries; connection count by client (a connection
leak after a deploy is common); storage autoscaling.
**Fix:** kill the runaway query; fix the pool size; scale the instance or add a reader. Running
out of storage is an outage, so it pages.

## sqs-dead-letter-queue

**Means:** messages failed their retries and landed in a dead-letter queue. The work they carry
didn't happen. It alerts once, then stays quiet until the queue is empty.
**Check:** a sample message and the consumer's logs for its ID.
**Fix:** fix the consumer, then redrive the messages (`aws sqs start-message-move-task`) or delete
them knowingly.

## sqs-queue-age

**Means:** the oldest message has waited longer than the queue's limit: consumers are down, too
few, or stuck on one message.
**Check:** the consumers are running; their concurrency; a message that crashes them every time.

## lambda

**Means:** errors, throttling, a p95 at 90% of the timeout (the slow tail is about to time out),
or concurrency at 90% of its cap.
**Check:** the function's logs and recent deploys; downstream latency for duration; reserved and
account concurrency for throttles.

## redis

**Means:** engine CPU (Redis runs commands on one thread), memory, or evictions. Evictions mean
keys are dropped to make room.
**Check:** slow commands (`SLOWLOG GET`), big keys, a missing TTL.
**Fix:** fix the command or the TTL; scale the node.

## guardduty

**Means:** GuardDuty reported a finding. High ones page.
**Check:** the finding in the GuardDuty console: what it saw, from where, on which resource.
Don't delete the resource first: the evidence is on it.
**Fix:** contain (revoke the credentials, isolate the instance), then investigate. Archive a finding
only with the reason written down.

## logging-stopped

**Means:** a log stream your security alerts depend on has had no events for hours, so those
alerts can't fire.
**Check:** the service is running; its log shipping (the agent, the forwarder, the index filters);
a deploy that changed the log format.

## security-log-alerts

**Means:** one of your own security searches matched (a role change, an email change, a burst of
signups). The message says what it looks for.
**Check:** who did it, from where, and whether someone asked for it.
