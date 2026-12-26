module "onepassword" {
  source = "../managed-credential"

  credentials = {
    for k, v in var.tokens : k => {
      username    = var.account_id
      password    = cloudflare_account_token.this[k].value
      onepassword = v.onepassword
    }
  }
}

moved {
  from = onepassword_item.token
  to   = module.onepassword.onepassword_item.this
}
