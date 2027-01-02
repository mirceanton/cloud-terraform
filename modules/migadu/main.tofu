locals {
  all_aliases = merge([
    for local_part, mb in var.mailboxes : {
      for alias in mb.aliases :
      "${local_part}:${alias}" => {
        alias_local_part   = alias
        mailbox_local_part = local_part
      }
    }
  ]...)

  all_identities = merge([
    for local_part, mb in var.mailboxes : {
      for identity in mb.identities :
      "${local_part}:${identity.local_part}" => merge(identity, { mailbox_local_part = local_part })
    }
  ]...)

  # Identities that log in with a password of their own
  password_identities = {
    for key, identity in local.all_identities : key => identity if identity.password_use == "custom"
  }
}

resource "migadu_mailbox" "mailbox" {
  for_each = var.mailboxes

  name                    = each.value.name
  local_part              = each.key
  domain_name             = var.domain_name
  spam_action             = each.value.spam_action
  spam_aggressiveness     = each.value.spam_aggressiveness
  may_receive             = each.value.may_receive
  may_send                = each.value.may_send
  may_access_imap         = each.value.may_access_imap
  may_access_pop3         = each.value.may_access_pop3
  may_access_manage_sieve = each.value.may_access_manage_sieve
  password_method         = "password"
  password                = random_password.mailbox[each.key].result
  password_recovery_email = var.password_recovery_email
}

resource "migadu_alias" "aliases" {
  for_each = local.all_aliases

  domain_name  = var.domain_name
  local_part   = each.value.alias_local_part
  destinations = ["${each.value.mailbox_local_part}@${var.domain_name}"]
}

resource "migadu_identity" "identities" {
  for_each = local.all_identities

  domain_name  = var.domain_name
  local_part   = each.value.mailbox_local_part
  identity     = each.value.local_part
  name         = each.value.name
  may_send     = each.value.may_send
  may_receive  = each.value.may_receive
  password_use = each.value.password_use
  password     = contains(keys(local.password_identities), each.key) ? random_password.identity[each.key].result : null

  may_access_imap         = each.value.may_access_imap
  may_access_pop3         = each.value.may_access_pop3
  may_access_manage_sieve = each.value.may_access_manage_sieve

  depends_on = [migadu_mailbox.mailbox]
}
