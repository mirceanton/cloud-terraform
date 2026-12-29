variable "account_id" {
  description = "The Cloudflare account ID the buckets and tokens live in."
  type        = string
}

variable "buckets" {
  description = "Map of R2 buckets to create. Map key is the bucket name."
  type = map(object({
    location = optional(string, "weur")

    # Serves the bucket publicly on a custom domain (one level under a zone, so Universal SSL covers it).
    custom_domain = optional(object({
      zone_id = string
      domain  = string
    }))

    # Delete every object this many days after upload. Null keeps objects forever.
    expire_after_days = optional(number)

    cors_rules = optional(list(object({
      id              = string
      allowed_origins = list(string)
      allowed_methods = list(string)
      allowed_headers = optional(list(string), [])
      expose_headers  = optional(list(string), [])
      max_age_seconds = optional(number, 3600)
    })), [])

    # Bucket-scoped S3 credentials. The S3 access key id is the API token id and the secret access
    # key is the SHA-256 of the token value (see Cloudflare's R2 "API tokens" docs).
    credentials = optional(object({
      permission_group = optional(string, "Workers R2 Storage Bucket Item Write")
      rotation_days    = optional(number, 30)
      validity_days    = optional(number, 60)
      onepassword = object({
        vault = string
        item  = string
      })
    }))
  }))
  default = {}

  validation {
    condition = alltrue([
      for b in var.buckets : b.credentials.validity_days > b.credentials.rotation_days if b.credentials != null
    ])
    error_message = "validity_days must be greater than rotation_days, otherwise a token expires before it is rotated."
  }
}
