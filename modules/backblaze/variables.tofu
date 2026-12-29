variable "buckets" {
  description = "Map of B2 buckets to create. Map key is the bucket name."
  type = map(object({
    bucket_type = optional(string, "allPrivate")
    bucket_info = optional(map(string), { managed_by = "github.com/mirceanton/cloud-terraform" })
    lifecycle_rules = optional(list(object({
      file_name_prefix              = string
      days_from_uploading_to_hiding = optional(number)
      days_from_hiding_to_deleting  = optional(number)
    })), [])
    # Turns on object lock: each upload cannot be deleted for this many days. Setting or removing it on an
    # existing bucket replaces the bucket. That fails while the module has keys: create_before_destroy on the keys
    # also applies to the buckets, and the old bucket still has the name.
    object_lock_days = optional(number)
    cors_rules = optional(list(object({
      cors_rule_name     = string
      allowed_origins    = list(string)
      allowed_headers    = list(string)
      allowed_operations = list(string)
      max_age_seconds    = number
    })), [])
  }))
  default = {}

  validation {
    condition = alltrue([
      for name, b in var.buckets :
      contains(["allPrivate", "allPublic"], b.bucket_type)
    ])
    error_message = "bucket_type must be either 'allPrivate' or 'allPublic'"
  }
}

variable "keys" {
  description = "Map of application keys to create. Map key is the key name. Set bucket_name to scope to a specific bucket; leave null for account-level."
  type = map(object({
    capabilities  = list(string)
    bucket_name   = optional(string)
    name_prefix   = optional(string)
    rotation_days = optional(number)
    onepassword = optional(object({
      vault = string
      item  = string
    }))
  }))
  default = {}
}
