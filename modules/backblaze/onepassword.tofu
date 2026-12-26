module "onepassword" {
  source = "../managed-credential"

  credentials = {
    for k, v in var.keys : k => {
      username    = b2_application_key.this[k].application_key_id
      password    = b2_application_key.this[k].application_key
      onepassword = v.onepassword
    }
  }
}

moved {
  from = onepassword_item.key
  to   = module.onepassword.onepassword_item.this
}
