resource "cloudflare_r2_bucket" "this" {
  for_each = var.buckets

  account_id = var.account_id
  name       = each.key
  location   = each.value.location
}

resource "cloudflare_r2_custom_domain" "this" {
  for_each = { for k, v in var.buckets : k => v if v.custom_domain != null }

  account_id  = var.account_id
  bucket_name = cloudflare_r2_bucket.this[each.key].name
  zone_id     = each.value.custom_domain.zone_id
  domain      = each.value.custom_domain.domain
  enabled     = true
  min_tls     = "1.2"
}

resource "cloudflare_r2_bucket_lifecycle" "this" {
  for_each = { for k, v in var.buckets : k => v if v.expire_after_days != null }

  account_id  = var.account_id
  bucket_name = cloudflare_r2_bucket.this[each.key].name

  rules = [{
    id         = "expire-after-${each.value.expire_after_days}d"
    enabled    = true
    conditions = { prefix = "" }
    delete_objects_transition = {
      condition = { type = "Age", max_age = each.value.expire_after_days * 86400 }
    }
    abort_multipart_uploads_transition = {
      condition = { type = "Age", max_age = 86400 }
    }
  }]
}

resource "cloudflare_r2_bucket_cors" "this" {
  for_each = { for k, v in var.buckets : k => v if length(v.cors_rules) > 0 }

  account_id  = var.account_id
  bucket_name = cloudflare_r2_bucket.this[each.key].name

  rules = [
    for rule in each.value.cors_rules : {
      id = rule.id
      allowed = {
        origins = rule.allowed_origins
        methods = rule.allowed_methods
        headers = rule.allowed_headers
      }
      expose_headers  = rule.expose_headers
      max_age_seconds = rule.max_age_seconds
    }
  ]
}
