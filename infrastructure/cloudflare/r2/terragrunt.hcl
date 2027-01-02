include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_repo_root()}/modules/cloudflare-r2"
}

dependency "mirceanton_com" {
  config_path = "../zones/mirceanton.com"

  mock_outputs                            = { zone_id = "00000000000000000000000000000000" }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  account_id = get_env("CLOUDFLARE_ACCOUNT_ID")

  buckets = {
    # Homelab Wrapped (public-ops): rendered share images and story videos. Public on its own
    # domain, cache only (the renderer re-creates anything missing), so objects expire after 30 days.
    "homelab-wrapped-media" = {
      custom_domain = {
        zone_id = dependency.mirceanton_com.outputs.zone_id
        domain  = "wrapped-media.mirceanton.com"
      }
      expire_after_days = 30
      cors_rules = [{
        id              = "player-download"
        allowed_origins = ["https://wrapped.mirceanton.com"]
        allowed_methods = ["GET", "HEAD"]
        expose_headers  = ["Content-Length", "Content-Type", "ETag"]
        max_age_seconds = 86400
      }]
      credentials = {
        onepassword = {
          vault = "kubernetes-public-cloud"
          item  = "Homelab Wrapped - R2"
        }
      }
    }

    # Postgres backups of the public cluster (public-ops), one folder per database. CloudNativePG deletes
    # the old ones itself, so nothing expires here.
    "public-ops-cnpg" = {
      credentials = {
        onepassword = {
          vault = "kubernetes-public-cloud"
          item  = "CNPG Backups - R2"
        }
      }
    }
  }
}
