variable "account_id" {
  description = "The Cloudflare account ID to create tokens in."
  type        = string
}

variable "tokens" {
  description = "Map of API tokens to create. Map key becomes the token name unless name is set."
  type = map(object({
    name          = optional(string)
    rotation_days = optional(number, 30)
    validity_days = optional(number, 33)
    condition = optional(object({
      request_ip = optional(object({
        in     = optional(list(string))
        not_in = optional(list(string))
      }))
    }))
    policies = list(object({
      effect            = optional(string, "allow")
      permission_groups = list(string)
      resources         = map(string)
    }))
    onepassword = optional(object({
      vault = string
      item  = string
    }))
  }))
  default = {}
}
