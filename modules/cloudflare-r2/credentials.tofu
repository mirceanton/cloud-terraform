locals {
  credentialed = { for k, v in var.buckets : k => v if v.credentials != null }
  endpoint     = "https://${var.account_id}.r2.cloudflarestorage.com"

  # The S3 access key id is the token id, the secret access key is the SHA-256 of the token value.
  s3_credentials = {
    for k, v in local.credentialed : k => {
      username = nonsensitive(module.token.token_ids[k])
      password = sha256(module.token.tokens[k])
      url      = local.endpoint

      section = {
        label = "R2"
        fields = [
          { label = "access_key_id", type = "STRING", value = nonsensitive(module.token.token_ids[k]) },
          { label = "secret_access_key", type = "CONCEALED", value = sha256(module.token.tokens[k]) },
          { label = "endpoint", type = "URL", value = local.endpoint },
          { label = "bucket", type = "STRING", value = cloudflare_r2_bucket.this[k].name },
          {
            label = "public_base_url"
            type  = "URL"
            value = v.custom_domain != null ? "https://${v.custom_domain.domain}" : ""
          },
        ]
      }

      onepassword = v.credentials.onepassword
    }
  }
}

# No onepassword target here: the token itself is not what consumers need, see s3_credentials.
module "token" {
  source = "../cloudflare-account-token"

  account_id = var.account_id
  tokens = {
    for k, v in local.credentialed : k => {
      name          = "r2-${k}"
      rotation_days = v.credentials.rotation_days
      validity_days = v.credentials.validity_days
      policies = [{
        permission_groups = [v.credentials.permission_group]
        resources = {
          "com.cloudflare.edge.r2.bucket.${var.account_id}_default_${cloudflare_r2_bucket.this[k].name}" = "*"
        }
      }]
    }
  }
}

module "onepassword" {
  source      = "../managed-credential"
  credentials = local.s3_credentials
}

moved {
  from = time_rotating.expiry
  to   = module.token.time_rotating.expiry
}

moved {
  from = cloudflare_account_token.this
  to   = module.token.cloudflare_account_token.this
}

moved {
  from = onepassword_item.this
  to   = module.onepassword.onepassword_item.this
}
