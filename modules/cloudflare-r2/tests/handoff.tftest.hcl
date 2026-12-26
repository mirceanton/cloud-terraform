# Mocked resources get their computed values anew on every plan, so an in-place update and a replacement look the
# same here: these tests cannot tell whether rotation really issues a new token. The time provider is real, it needs
# neither credentials nor network.
mock_provider "cloudflare" {
  mock_data "cloudflare_account_api_token_permission_groups_list" {
    defaults = {
      result = [
        { id = "r2-write-id", name = "Workers R2 Storage Bucket Item Write", category = "other", is_selectable = true, scopes = [] },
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
  buckets = {
    media = {
      custom_domain = { zone_id = "some-zone", domain = "media.example.com" }
      credentials   = { onepassword = { vault = "some-vault", item = "Media - R2" } }
    }
    private = {
      credentials = { onepassword = { vault = "some-vault", item = "Private - R2" } }
    }
    uncredentialed = {}
  }
}

run "hands_off_s3_credentials" {
  assert {
    condition     = keys(module.onepassword.items) == ["media", "private"]
    error_message = "Only buckets with credentials may get a 1Password item."
  }
  assert {
    condition = (
      local.s3_credentials["media"].username == "some-id"
      && local.s3_credentials["media"].password == sha256("some-secret")
      && local.s3_credentials["media"].url == "https://some-account.r2.cloudflarestorage.com"
      && local.s3_credentials["media"].onepassword == { vault = "some-vault", item = "Media - R2" }
    )
    error_message = "The login must be the token ID and the SHA-256 of the token value."
  }
  assert {
    condition = [for f in local.s3_credentials["media"].section.fields : "${f.label}|${f.type}|${nonsensitive(f.value)}"] == [
      "access_key_id|STRING|some-id",
      "secret_access_key|CONCEALED|${sha256("some-secret")}",
      "endpoint|URL|https://some-account.r2.cloudflarestorage.com",
      "bucket|STRING|media",
      "public_base_url|URL|https://media.example.com",
    ]
    error_message = "The R2 section must hold everything an S3 client needs."
  }
  assert {
    condition     = local.s3_credentials["media"].section.label == "R2" && local.s3_credentials["private"].section.fields[4].value == ""
    error_message = "Buckets without a custom domain must have an empty public_base_url."
  }
}
