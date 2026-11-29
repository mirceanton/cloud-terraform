variable "items" {
  description = <<-EOT
    1Password items to generate, keyed by an arbitrary name. Each entry creates one Login item
    holding randomly generated secrets. A secret named "password" lands in the item's built-in
    password field; every other secret becomes a concealed field in a "Secrets" section, so it is
    addressable by its name. `username` is a plain (non-generated) value for the username field.

    rotation_days = null means the secret is generated once and never rotated. Only set it for
    secrets the consuming app can pick up a new value for without losing data.
  EOT
  type = map(object({
    vault    = string
    title    = string
    username = optional(string)
    secrets = map(object({
      length        = optional(number, 32)
      rotation_days = optional(number)
    }))
  }))
}
