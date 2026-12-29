# A key that loses its bucket_id silently becomes an account-level key.

mock_provider "b2" {}
mock_provider "onepassword" {}
mock_provider "time" {}

# Mocked buckets all get the same generated ID, so set them to tell the buckets apart.
override_resource {
  target = b2_bucket.this["first"]
  values = { bucket_id = "first-id" }
}

override_resource {
  target = b2_bucket.this["second"]
  values = { bucket_id = "second-id" }
}

run "key_is_limited_to_its_bucket" {
  # The bucket ID is only known after the (mocked) apply.
  command = apply

  variables {
    buckets = { first = {}, second = {} }
    keys = {
      scoped  = { capabilities = ["listFiles"], bucket_name = "second" }
      account = { capabilities = ["listFiles"] }
    }
  }

  assert {
    condition     = b2_application_key.this["scoped"].bucket_id == "second-id"
    error_message = "A key with bucket_name must be limited to that bucket."
  }

  assert {
    condition     = b2_application_key.this["account"].bucket_id == null
    error_message = "A key without bucket_name must be account-level."
  }
}
