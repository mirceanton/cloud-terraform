# The bucket scope is a hand-built resource string, so a mistake in it can widen what a token reaches.

mock_provider "cloudflare" {
  mock_data "cloudflare_account_api_token_permission_groups_list" {
    defaults = {
      result = [{
        id            = "item-write"
        name          = "Workers R2 Storage Bucket Item Write"
        category      = "r2"
        is_selectable = true
        scopes        = []
      }]
    }
  }
}

mock_provider "onepassword" {}

mock_provider "time" {
  mock_resource "time_rotating" {
    defaults = { rfc3339 = "2026-01-01T00:00:00Z" }
  }
}

run "token_is_limited_to_its_bucket" {
  command = plan

  variables {
    account_id = "account"
    buckets = {
      private = { credentials = { onepassword = { vault = "vault", item = "item" } } }
      other   = {}
    }
  }

  assert {
    condition     = keys(cloudflare_account_token.this) == ["private"]
    error_message = "Only buckets with credentials may get a token."
  }

  assert {
    condition = (
      length(cloudflare_account_token.this["private"].policies) == 1 &&
      jsondecode(cloudflare_account_token.this["private"].policies[0].resources) == {
        "com.cloudflare.edge.r2.bucket.account_default_private" = "*"
      }
    )
    error_message = "The token must only reach its own bucket."
  }

  assert {
    condition     = [for group in cloudflare_account_token.this["private"].policies[0].permission_groups : group.id] == ["item-write"]
    error_message = "The token must only get the requested permission group."
  }
}
