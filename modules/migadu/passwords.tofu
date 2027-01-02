resource "time_rotating" "mailbox_password" {
  for_each      = var.mailboxes
  rotation_days = each.value.managed_password.rotation_days
}

resource "random_password" "mailbox" {
  for_each = var.mailboxes

  length      = 32
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
  min_special = 1

  # The id changes when a rotation is due, but not when rotation_days is edited.
  lifecycle {
    replace_triggered_by = [time_rotating.mailbox_password[each.key].id]
  }
}

resource "time_rotating" "identity_password" {
  for_each      = local.password_identities
  rotation_days = each.value.managed_password.rotation_days
}

resource "random_password" "identity" {
  for_each = local.password_identities

  length      = 32
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
  min_special = 1

  lifecycle {
    replace_triggered_by = [time_rotating.identity_password[each.key].id]
  }
}
