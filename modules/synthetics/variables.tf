variable "env" {
  description = "Environment name, used in test names and the env tag."
  type        = string
}

variable "notify" {
  description = "Handles for a failed check: urgent pages (most endpoints), alert doesn't (set urgent = false on the endpoint)."
  type = object({
    alert  = string
    urgent = string
  })
}

variable "tags" {
  description = "Extra tags on every test."
  type        = list(string)
  default     = []
}

variable "endpoints" {
  description = <<-EOT
    HTTPS endpoints to check from outside, keyed by a short name. Each gets an HTTP test (status and
    response time) and, while ssl_days > 0, a certificate test that fails ssl_days before expiry.
    Two locations every five minutes is a cheap default: a test only alerts after failing for
    min_failure_minutes, retried, so one bad network path doesn't page anyone.
  EOT
  type = map(object({
    url                 = string
    expect_status       = optional(number, 200)
    max_response_ms     = optional(number, 5000)
    locations           = optional(list(string), ["aws:us-east-1", "aws:eu-west-1"])
    every_seconds       = optional(number, 300)
    min_failure_minutes = optional(number, 1)
    ssl_days            = optional(number, 14)
    urgent              = optional(bool, true)
  }))

  validation {
    condition     = alltrue([for e in values(var.endpoints) : can(regex("^https://[a-z0-9.-]+(:[0-9]+)?(/.*)?$", e.url))])
    error_message = "Each endpoint url must be https://host[:port][/path]."
  }

  validation {
    condition     = alltrue([for e in values(var.endpoints) : contains([60, 300, 900, 1800, 3600], e.every_seconds)])
    error_message = "every_seconds must be 60, 300, 900, 1800 or 3600."
  }
}
