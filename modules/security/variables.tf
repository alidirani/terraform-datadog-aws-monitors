variable "env" {
  description = "Environment name, used in monitor names and the env tag."
  type        = string
}

variable "notify" {
  description = "security: the channel (and people) security events go to. urgent: who is paged for high-severity findings."
  type = object({
    security = string
    urgent   = string
  })
}

variable "runbook_url" {
  description = "Base URL of your runbook (anchors: guardduty, logging-stopped, security-log-alerts). Null leaves the link out."
  type        = string
  default     = null
}

variable "tags" {
  description = "Extra tags on every monitor."
  type        = list(string)
  default     = []
}

variable "guardduty" {
  description = "GuardDuty findings forwarded to Datadog logs (the AWS integration's log forwarder, source amazon_guardduty). One monitor group per finding, so each finding is one notification."
  type = object({
    filter = optional(string, "source:amazon_guardduty")
  })
  default = null
}

variable "logging_watch" {
  description = "Log streams that must never go quiet, keyed by a short name: a security log (request logs, audit events) that stops is an outage of your detection. The monitor fires when the query matched nothing for the window."
  type = map(object({
    query  = string
    window = optional(string, "6h")
  }))
  default = {}
}

variable "log_alerts" {
  description = "Your own security log searches, keyed by a short name: privilege changes, an account's email changed, a burst of signups. Fires when the count over window reaches threshold."
  type = map(object({
    query       = string
    threshold   = optional(number, 1)
    window      = optional(string, "15m")
    urgent      = optional(bool, false)
    description = string
    group_by    = optional(string)
  }))
  default = {}

  validation {
    condition     = alltrue([for a in values(var.log_alerts) : contains(["5m", "10m", "15m", "30m", "1h", "4h", "1d"], a.window)])
    error_message = "log_alerts[*].window must be one of 5m, 10m, 15m, 30m, 1h, 4h, 1d."
  }
}
