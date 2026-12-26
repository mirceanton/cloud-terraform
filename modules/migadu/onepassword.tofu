module "onepassword" {
  source = "../managed-credential"

  credentials = {
    for k, v in local.managed_password_mailboxes : k => {
      username = "${k}@${var.domain_name}"
      password = random_password.mailbox[k].result
      onepassword = {
        vault = v.managed_password.onepassword.vault
        item  = coalesce(v.managed_password.onepassword.item, "Migadu - ${title(v.name)}")
      }
    }
  }
}

moved {
  from = onepassword_item.mailbox
  to   = module.onepassword.onepassword_item.this
}
