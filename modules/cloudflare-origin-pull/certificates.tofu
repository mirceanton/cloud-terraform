# A CA used for nothing else, so an origin that trusts it accepts only this zone.
resource "tls_private_key" "ca" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "tls_self_signed_cert" "ca" {
  private_key_pem       = tls_private_key.ca.private_key_pem
  is_ca_certificate     = true
  set_subject_key_id    = true
  validity_period_hours = var.ca_validity_days * 24
  allowed_uses          = ["cert_signing", "crl_signing"]

  subject {
    common_name = "${var.name} CA"
  }
}

resource "tls_private_key" "client" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "tls_cert_request" "client" {
  private_key_pem = tls_private_key.client.private_key_pem

  subject {
    common_name = var.name
  }
}

resource "tls_locally_signed_cert" "client" {
  ca_private_key_pem    = tls_private_key.ca.private_key_pem
  ca_cert_pem           = tls_self_signed_cert.ca.cert_pem
  cert_request_pem      = tls_cert_request.client.cert_request_pem
  validity_period_hours = var.validity_days * 24
  early_renewal_hours   = var.renew_before_days * 24
  allowed_uses          = ["digital_signature", "key_encipherment", "client_auth"]

  lifecycle {
    create_before_destroy = true
  }
}
