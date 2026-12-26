# Mocked resources get their computed values anew on every plan, so an in-place update and a replacement look the
# same here: these tests cannot tell whether rotation really issues a new key. The time provider is real, it needs
# neither credentials nor network.
mock_provider "b2" {
  mock_resource "b2_application_key" {
    defaults = { application_key_id = "some-id", application_key = "some-secret" }
  }
}

mock_provider "onepassword" {}

variables {
  buckets = { data = {} }
  keys = {
    stored = {
      capabilities  = ["readFiles"]
      bucket_name   = "data"
      rotation_days = 7
      onepassword   = { vault = "some-vault", item = "Stored" }
    }
    default = {
      capabilities = ["readFiles"]
    }
  }
}

run "issues_keys" {
  assert {
    condition     = output.keys["stored"].key_id == "some-id" && output.keys["stored"].key_secret == "some-secret"
    error_message = "The key must be issued."
  }
  assert {
    condition     = keys(module.onepassword.items) == ["stored"]
    error_message = "Only keys with a 1Password target may be handed off."
  }
  assert {
    condition     = time_rotating.key_rotation["stored"].rotation_days == 7 && time_rotating.key_rotation["default"].rotation_days == 30
    error_message = "Keys must rotate on their own interval, or every 30 days."
  }
}
