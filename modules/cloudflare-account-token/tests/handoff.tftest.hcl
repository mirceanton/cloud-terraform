# Mocked resources get their computed values anew on every plan, so an in-place update and a replacement look the
# same here: these tests cannot tell whether rotation really issues a new token. The time provider is real, it needs
# neither credentials nor network.
mock_provider "cloudflare" {
  mock_data "cloudflare_account_api_token_permission_groups_list" {
    defaults = {
      result = [
        { id = "dns-write-id", name = "DNS Write", category = "other", is_selectable = true, scopes = [] },
        { id = "zone-read-id", name = "Zone Read", category = "other", is_selectable = true, scopes = [] },
      ]
    }
  }
  mock_resource "cloudflare_account_token" {
    defaults = { id = "some-id", value = "some-secret" }
  }
}

mock_provider "onepassword" {}

variables {
  account_id = "some-account"
  tokens = {
    stored = {
      rotation_days = 5
      validity_days = 7
      policies = [{
        permission_groups = ["DNS Write", "Zone Read"]
        resources         = { "com.cloudflare.api.account.zone.some-zone" = "*" }
      }]
      onepassword = { vault = "some-vault", item = "Stored" }
    }
    default = {
      name     = "custom-name"
      policies = [{ permission_groups = ["Zone Read"], resources = { "com.cloudflare.api.account.some-account" = "*" } }]
    }
  }
}

run "issues_tokens" {
  assert {
    condition     = output.tokens["stored"] == "some-secret" && output.token_ids["stored"] == "some-id"
    error_message = "The token must be issued."
  }
  assert {
    condition     = cloudflare_account_token.this["stored"].name == "stored" && cloudflare_account_token.this["default"].name == "custom-name"
    error_message = "Tokens must be named after their key unless a name is given."
  }
  assert {
    condition     = [for g in cloudflare_account_token.this["stored"].policies[0].permission_groups : g.id] == ["dns-write-id", "zone-read-id"]
    error_message = "Permission groups must be resolved by name."
  }
  assert {
    condition     = keys(module.onepassword.items) == ["stored"]
    error_message = "Only tokens with a 1Password target may be handed off."
  }
  assert {
    condition     = time_rotating.expiry["stored"].rotation_days == 5 && time_rotating.expiry["default"].rotation_days == 30
    error_message = "Tokens must rotate on their own interval, or every 30 days."
  }
  assert {
    condition     = cloudflare_account_token.this["stored"].expires_on == timeadd(time_rotating.expiry["stored"].rfc3339, "168h")
    error_message = "Tokens must expire validity_days after they were issued."
  }
}
