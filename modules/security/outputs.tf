output "monitor_ids" {
  description = "Monitor IDs: guardduty_<high|medium>, logging_<name>, alert_<name>."
  value = merge(
    { for k, m in datadog_monitor.guardduty : "guardduty_${k}" => m.id },
    { for k, m in datadog_monitor.logging_stopped : "logging_${k}" => m.id },
    { for k, m in datadog_monitor.log_alert : "alert_${k}" => m.id },
  )
}
