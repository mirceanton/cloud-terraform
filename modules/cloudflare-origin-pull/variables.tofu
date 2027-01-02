variable "zone_id" {
  description = "The zone whose proxied hostnames connect to their origin with the certificate."
  type        = string
}

variable "name" {
  description = "Common name of the certificates, to recognise them in logs."
  type        = string
}

variable "ca_validity_days" {
  description = "How long the CA is valid. Origins trust the CA, so replacing it needs a change on their side too."
  type        = number
  default     = 3650
}

variable "validity_days" {
  description = "How long the certificate Cloudflare presents is valid."
  type        = number
  default     = 365
}

variable "renew_before_days" {
  description = "Replace the certificate on the first apply within this many days of its expiry."
  type        = number
  default     = 60

  validation {
    condition     = var.renew_before_days < var.validity_days
    error_message = "renew_before_days must be lower than validity_days, otherwise every apply replaces the certificate."
  }
}

variable "onepassword" {
  description = "Where to write the CA certificate that origins have to trust. The private keys are never written there."
  type = object({
    vault = string
    item  = string
  })
}
