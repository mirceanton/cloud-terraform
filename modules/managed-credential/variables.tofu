variable "credentials" {
  description = <<-EOT
    Issued credentials to hand off, keyed by a non-secret name. Each one with a `onepassword` target gets a
    login item there; leave the target null to skip the hand-off.

    Rotation stays with the caller, because replace_triggered_by only accepts resources of its own module: put a
    time_rotating next to the resource that issues the secret and list it in that resource's
    replace_triggered_by, so that every rotation issues a new secret value. This module then stores it.
  EOT
  type = map(object({
    username = string
    password = string
    url      = optional(string)

    # Extra fields for consumers that need more than a username and a password.
    section = optional(object({
      label = string
      fields = list(object({
        label = string
        type  = optional(string, "STRING")
        value = string
      }))
    }))

    onepassword = optional(object({
      vault = string
      item  = string
    }))
  }))
  default = {}
}
