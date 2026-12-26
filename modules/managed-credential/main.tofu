locals {
  # Only the targets, so that no secret value ever reaches a for_each.
  targets = { for k, v in var.credentials : k => v.onepassword if v.onepassword != null }
}

data "onepassword_vault" "this" {
  for_each = toset([for target in local.targets : target.vault])
  name     = each.key
}

resource "onepassword_item" "this" {
  for_each = local.targets

  vault    = data.onepassword_vault.this[each.value.vault].uuid
  title    = each.value.item
  category = "login"

  username = var.credentials[each.key].username
  password = var.credentials[each.key].password
  url      = var.credentials[each.key].url

  dynamic "section" {
    for_each = var.credentials[each.key].section[*]
    content {
      label = section.value.label

      dynamic "field" {
        for_each = section.value.fields
        content {
          label = field.value.label
          type  = field.value.type
          value = field.value.value
        }
      }
    }
  }

  note_value = "This item is managed by github.com/mirceanton/cloud-terraform. Do not edit it manually."
}
