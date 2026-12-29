data "cloudflare_account_api_token_permission_groups_list" "all" {
  account_id = var.account_id
}

locals {
  _permission_groups_grouped = {
    for pg in data.cloudflare_account_api_token_permission_groups_list.all.result :
    pg.name => pg.id...
  }
  permission_groups_by_name = { for name, ids in local._permission_groups_grouped : name => ids[0] }

  credentialed = { for k, v in var.buckets : k => v if v.credentials != null }
  endpoint     = "https://${var.account_id}.r2.cloudflarestorage.com"
}

resource "time_rotating" "expiry" {
  for_each      = local.credentialed
  rotation_days = each.value.credentials.rotation_days
}

resource "cloudflare_account_token" "this" {
  for_each = local.credentialed

  account_id = var.account_id
  name       = "r2-${each.key}"

  policies = [{
    effect            = "allow"
    permission_groups = [{ id = local.permission_groups_by_name[each.value.credentials.permission_group] }]
    resources = jsonencode({
      "com.cloudflare.edge.r2.bucket.${var.account_id}_default_${cloudflare_r2_bucket.this[each.key].name}" = "*"
    })
  }]

  expires_on = timeadd(time_rotating.expiry[each.key].rfc3339, "${each.value.credentials.validity_days * 24}h")

  # Moving expires_on only extends the token, its value stays the same: only a replacement rotates it. The id
  # changes when a rotation is due, but not when rotation_days is edited.
  lifecycle {
    create_before_destroy = true
    replace_triggered_by  = [time_rotating.expiry[each.key].id]
  }
}

data "onepassword_vault" "this" {
  for_each = toset([for k, v in local.credentialed : v.credentials.onepassword.vault])
  name     = each.key
}

resource "onepassword_item" "this" {
  for_each = local.credentialed

  vault    = data.onepassword_vault.this[each.value.credentials.onepassword.vault].uuid
  title    = each.value.credentials.onepassword.item
  category = "login"

  username = cloudflare_account_token.this[each.key].id
  password = sha256(cloudflare_account_token.this[each.key].value)
  url      = local.endpoint

  section {
    label = "R2"

    field {
      label = "access_key_id"
      type  = "STRING"
      value = cloudflare_account_token.this[each.key].id
    }
    field {
      label = "secret_access_key"
      type  = "CONCEALED"
      value = sha256(cloudflare_account_token.this[each.key].value)
    }
    field {
      label = "endpoint"
      type  = "URL"
      value = local.endpoint
    }
    field {
      label = "bucket"
      type  = "STRING"
      value = cloudflare_r2_bucket.this[each.key].name
    }
    field {
      label = "public_base_url"
      type  = "URL"
      value = each.value.custom_domain != null ? "https://${each.value.custom_domain.domain}" : ""
    }
  }

  note_value = "This item is managed by github.com/mirceanton/cloud-terraform. Do not edit it manually."
}
