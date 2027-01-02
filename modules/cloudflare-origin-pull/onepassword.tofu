data "onepassword_vault" "this" {
  name = var.onepassword.vault
}

resource "onepassword_item" "ca" {
  vault    = data.onepassword_vault.this.uuid
  title    = var.onepassword.item
  category = "login"
  username = tls_self_signed_cert.ca.subject[0].common_name

  section {
    label = "CA"

    # Base64, as a PEM file has several lines and a text field only has one.
    field {
      label = "ca_certificate_base64"
      type  = "STRING"
      value = base64encode(tls_self_signed_cert.ca.cert_pem)
    }
  }

  note_value = "This item is managed by github.com/mirceanton/cloud-terraform. Do not edit it manually."
}
