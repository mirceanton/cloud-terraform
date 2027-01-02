output "ca_certificate" {
  description = "The CA certificate that origins have to trust (PEM)"
  value       = tls_self_signed_cert.ca.cert_pem
}

output "certificate_expires_at" {
  description = "When the certificate Cloudflare presents expires"
  value       = tls_locally_signed_cert.client.validity_end_time
}
