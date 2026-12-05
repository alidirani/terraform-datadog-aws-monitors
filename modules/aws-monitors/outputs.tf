output "monitor_ids" {
  description = "Monitor IDs by key (e.g. ecs_no_running_tasks, rds_main_cpu), plus alb_<name>_latency for the composites."
  value = merge(
    { for k, m in datadog_monitor.this : k => m.id },
    { for k, m in datadog_monitor.alb_latency : "alb_${k}_latency" => m.id },
  )
}

output "monitor_count" {
  description = "How many monitors the module manages."
  value       = length(datadog_monitor.this) + length(datadog_monitor.alb_latency)
}
