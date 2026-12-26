output "items" {
  description = "Map of 1Password item UUIDs, keyed like var.credentials. Credentials without a target are absent."
  value       = { for k, item in onepassword_item.this : k => item.uuid }
}
