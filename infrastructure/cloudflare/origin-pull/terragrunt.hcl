include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_repo_root()}/modules/cloudflare-origin-pull"
}

dependency "mirceanton_com" {
  config_path = "../zones/mirceanton.com"

  mock_outputs                            = { zone_id = "00000000000000000000000000000000" }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  zone_id = dependency.mirceanton_com.outputs.zone_id
  name    = "mirceanton.com origin pull"

  # The public gateway in public-ops only accepts connections with a certificate from this CA.
  onepassword = {
    vault = "kubernetes-public-cloud"
    item  = "Cloudflare Origin Pull CA"
  }
}
