locals {
  secrets = merge([
    for item_key, item in var.items : {
      for name, secret in item.secrets : "${item_key}/${name}" => merge(secret, { item = item_key, name = name })
    }
  ]...)

  vault_names = toset([for item in var.items : item.vault])
}

# Never-rotated secrets get a trigger so far in the future that it effectively never fires.
resource "time_rotating" "secret" {
  for_each      = local.secrets
  rotation_days = coalesce(each.value.rotation_days, 36500)
}

resource "random_password" "secret" {
  for_each = local.secrets

  length  = each.value.length
  special = false # these end up in env vars, htpasswd and URLs: keep them free of escaping issues

  lifecycle {
    replace_triggered_by = [time_rotating.secret[each.key]]
  }
}

data "onepassword_vault" "this" {
  for_each = local.vault_names
  name     = each.key
}

resource "onepassword_item" "this" {
  for_each = var.items

  vault    = data.onepassword_vault.this[each.value.vault].uuid
  title    = each.value.title
  category = "login"

  username = each.value.username
  password = contains(keys(each.value.secrets), "password") ? random_password.secret["${each.key}/password"].result : null

  dynamic "section" {
    for_each = length([for name in keys(each.value.secrets) : name if name != "password"]) > 0 ? [1] : []
    content {
      label = "Secrets"

      dynamic "field" {
        for_each = [for name in keys(each.value.secrets) : name if name != "password"]
        content {
          label = field.value
          type  = "CONCEALED"
          value = random_password.secret["${each.key}/${field.value}"].result
        }
      }
    }
  }

  note_value = "This item is managed by github.com/mirceanton/cloud-terraform. Do not edit it manually."
}
