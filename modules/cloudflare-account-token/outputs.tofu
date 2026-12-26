output "tokens" {
  description = "Map of created API token values, keyed by the map key"
  sensitive   = true
  value = {
    for k, t in cloudflare_account_token.this : k => t.value
  }
}

output "token_ids" {
  description = "Map of created API token IDs, keyed by the map key"
  sensitive   = true # only to keep the IDs out of plan and apply logs
  value = {
    for k, t in cloudflare_account_token.this : k => t.id
  }
}

output "available_permission_groups" {
  description = "Sorted list of all Cloudflare permission group names valid for use in policies"
  sensitive   = true
  value       = sort(keys(local.permission_groups_by_name))
}
