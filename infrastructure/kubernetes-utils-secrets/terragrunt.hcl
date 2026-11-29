include "root" {
  path = find_in_parent_folders("root.hcl")
}

terraform {
  source = "${get_repo_root()}/modules/app-secrets"
}

inputs = {
  items = {
    # Admin password and key material for the lldap instance on the utils cluster.
    #  - password: only applied by lldap on first start, so it is not rotated.
    #  - jwt_secret: rotating it just signs everyone out.
    # The private key is deliberately not here: lldap keeps it in its data volume (and it must be
    # migrated with the data), and rotating it would invalidate every stored password.
    lldap = {
      vault = "kubernetes-utils"
      title = "LLDAP"
      secrets = {
        password   = {}
        jwt_secret = { length = 64, rotation_days = 90 }
      }
    }

    # Bootstrap admin: only read on an empty database, so it is not rotated.
    keycloak = {
      vault    = "kubernetes-utils"
      title    = "Keycloak"
      username = "admin"
      secrets  = { password = {} }
    }

    # `admin` user of the registry cache; rendered into an htpasswd line by the cluster.
    zot = {
      vault    = "kubernetes-utils"
      title    = "Zot - Admin"
      username = "admin"
      secrets  = { password = { rotation_days = 90 } }
    }
  }
}
