output "buckets" {
  description = "Map of created buckets, keyed by bucket name"
  value = {
    for k, b in cloudflare_r2_bucket.this : k => {
      name            = b.name
      endpoint        = local.endpoint
      public_base_url = try("https://${cloudflare_r2_custom_domain.this[k].domain}", null)
    }
  }
}
