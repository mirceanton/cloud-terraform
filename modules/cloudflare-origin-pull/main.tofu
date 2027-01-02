resource "cloudflare_authenticated_origin_pulls_settings" "this" {
  zone_id = var.zone_id
  enabled = true
}

resource "cloudflare_authenticated_origin_pulls_certificate" "this" {
  zone_id     = var.zone_id
  certificate = tls_locally_signed_cert.client.cert_pem
  private_key = tls_private_key.client.private_key_pem

  # Enabled first: uploading a certificate while the setting is off can leave Cloudflare presenting none at all.
  depends_on = [cloudflare_authenticated_origin_pulls_settings.this]

  lifecycle {
    create_before_destroy = true
  }
}

# Cloudflare needs a moment to roll out a new certificate. On a renewal, this keeps the old one until then.
resource "time_sleep" "rollout" {
  create_duration = "3m"
  triggers        = { certificate_id = cloudflare_authenticated_origin_pulls_certificate.this.certificate_id }

  lifecycle {
    create_before_destroy = true
  }
}
