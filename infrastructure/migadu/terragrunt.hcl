include "root" {
  path = find_in_parent_folders("root.hcl")
}

locals {
  domain_name    = "mirceanton.com"
  recovery_email = "mircea.pavel.anton@gmail.com"
}

terraform {
  source = "${get_repo_root()}/modules/migadu"
}

inputs = {
  domain_name             = local.domain_name
  password_recovery_email = local.recovery_email

  mailboxes = {
    # =============================================================================================
    # Personal Accounts
    # =============================================================================================
    "mircea" = {
      name             = "Personal"
      aliases          = ["me", "personal", "business", "contact", "dmarc"]
      managed_password = { rotation_days = 365 }
      identities = [
        # Read-only login for the IMAP MCP server. It reads this mailbox and cannot send.
        {
          local_part              = "assistant"
          name                    = "Assistant"
          password_use            = "custom"
          may_send                = false
          may_receive             = false
          may_access_imap         = true
          may_access_pop3         = false
          may_access_manage_sieve = false
          managed_password = {
            onepassword = {
              vault = "kubernetes-home-ops-cloud"
              item  = "Assistant IMAP"
            }
          }
        }
      ]
    }
    "spam" = {
      name             = "Spam"
      may_send         = false
      aliases          = ["junk"]
      managed_password = { rotation_days = 3650 }
    }

    # =============================================================================================
    # Bot Accounts
    # =============================================================================================
    "keycloak.bot" = {
      name            = "Keycloak"
      may_receive     = false
      may_access_imap = false
      managed_password = {
        onepassword = {
          vault = "kubernetes-utils-cloud"
          item  = "Keycloak - SMTP"
        }
      }
    }
    "affine.bot" = {
      name     = "Affine",
      aliases  = ["affine.mcp"]
      may_send = false
      managed_password = {
        onepassword = {
          vault = "kubernetes-home-ops-cloud"
          item  = "Affine - SMTP"
        }
      }
    }
    "paperless.bot" = {
      name     = "Paperless",
      may_send = false
      managed_password = {
        onepassword = {
          vault = "kubernetes-home-ops-cloud"
          item  = "Paperless - SMTP"
        }
      }
    }
    "truenas.bot" = {
      name        = "TrueNAS"
      may_receive = false
      managed_password = {
        onepassword = {
          vault = "truenas-terraform-cloud"
          item  = "TrueNAS SMTP"
        }
      }
    }
    "ldap.bot" = {
      name        = "LDAP",
      may_receive = false
      managed_password = {
        onepassword = {
          vault = "kubernetes-utils-cloud"
          item  = "LLDAP SMTP"
        }
      }
    }
    "agents.bot" = {
      name        = "Agents",
      may_receive = false
      # Send-as address. It must be an identity, not an alias: Migadu rejects MAIL FROM for an alias
      # (550 5.7.1). Authentication stays agents.bot@ with the mailbox password.
      identities = [{ local_part = "agents", name = "Homelab Agents" }]
      managed_password = {
        onepassword = {
          vault = "kubernetes-home-ops-cloud"
          item  = "Agents SMTP"
        }
      }
    }
  }
}
