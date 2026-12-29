include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "capabilities" {
  path   = "capabilities.hcl"
  expose = true
}

terraform {
  source = "${get_repo_root()}/modules/backblaze"
}

locals {
  full = include.capabilities.locals.full_capabilities
}

inputs = {
  buckets = {
    "mirceanton-obsidian-sync" = {
      bucket_type = "allPrivate"
      lifecycle_rules = [
        {
          file_name_prefix              = ""
          days_from_uploading_to_hiding = 0
          days_from_hiding_to_deleting  = 1
        }
      ]
    }

    "mirceanton-truenas-backup" = {
      bucket_type = "allPrivate"
      lifecycle_rules = [
        {
          file_name_prefix              = ""
          days_from_uploading_to_hiding = 0
          days_from_hiding_to_deleting  = 1
        }
      ]
    }

    # CloudNativePG (barman-cloud) base backups and WAL for the utils/admin cluster. Barman owns
    # retention, so files hidden by it are removed after a day instead of piling up as versions.
    "mirceanton-utils-cnpg-backup" = {
      bucket_type = "allPrivate"
      lifecycle_rules = [
        {
          file_name_prefix              = ""
          days_from_uploading_to_hiding = 0
          days_from_hiding_to_deleting  = 1
        }
      ]
    }

    # Nightly copy of Garage on the utils cluster, which holds the backups of the home cluster. Files that
    # are deleted or overwritten in Garage stay here for another 30 days.
    "mirceanton-garage-backup" = {
      bucket_type      = "allPrivate"
      object_lock_days = 30
      lifecycle_rules = [
        {
          file_name_prefix              = ""
          days_from_uploading_to_hiding = 0
          days_from_hiding_to_deleting  = 30
        }
      ]
    }

    # The harness DB keeps attachment metadata and shows files removed by this rule as expired.
    "mirceanton-harness-attachments" = {
      bucket_type = "allPrivate"
      lifecycle_rules = [
        {
          file_name_prefix              = ""
          days_from_uploading_to_hiding = 30
          days_from_hiding_to_deleting  = 1
        }
      ]
    }

    "tfstate-mikrotik-terraform" = {
      bucket_type = "allPrivate"
      lifecycle_rules = [
        {
          file_name_prefix             = ""
          days_from_hiding_to_deleting = 31
        }
      ]
    }

    "tfstate-truenas-terraform" = {
      bucket_type = "allPrivate"
      lifecycle_rules = [
        {
          file_name_prefix             = ""
          days_from_hiding_to_deleting = 31
        }
      ]
    }
  }

  keys = {
    # Used by the TrueNAS cloud sync tasks (truenas-terraform). A rotated key only reaches the NAS with the
    # next scheduled apply there, up to 8 hours later. Backups fail until then, so keep the interval long.
    "mirceanton-truenas-backup-main" = {
      capabilities  = local.full
      bucket_name   = "mirceanton-truenas-backup"
      rotation_days = 180
      onepassword = {
        vault = "truenas-terraform-cloud"
        item  = "Backblaze Backups"
      }
    }

    # =============================================================================================
    # Obsidian Sync -> Manual Rotation
    # =============================================================================================
    "mirceanton-obsidian-sync-desktop" = {
      capabilities  = local.full
      bucket_name   = "mirceanton-obsidian-sync"
      rotation_days = 90
      onepassword = {
        vault = "cloud-terraform-generated"
        item  = "Backblaze - obsidian-sync-desktop"
      }
    }
    "mirceanton-obsidian-sync-mobile" = {
      capabilities  = local.full
      bucket_name   = "mirceanton-obsidian-sync"
      rotation_days = 90
      onepassword = {
        vault = "cloud-terraform-generated"
        item  = "Backblaze - obsidian-sync-mobile"
      }
    }

    # Consumed by the CNPG ObjectStore on the utils cluster (admin-ops). Pods read it as env vars,
    # so a rotation needs a restart: keep the interval long.
    "mirceanton-utils-cnpg-backup" = {
      capabilities  = local.full
      bucket_name   = "mirceanton-utils-cnpg-backup"
      rotation_days = 180
      onepassword = {
        vault = "kubernetes-utils-cloud"
        item  = "Backblaze - CNPG Backups"
      }
    }

    # Used by the nightly Garage copy on the utils cluster (admin-ops). Without "deleteFiles" it can only
    # hide files, so a leaked key cannot destroy the backups.
    "mirceanton-garage-backup" = {
      capabilities  = ["listBuckets", "listFiles", "readFiles", "writeFiles"]
      bucket_name   = "mirceanton-garage-backup"
      rotation_days = 90
      onepassword = {
        vault = "kubernetes-utils-cloud"
        item  = "Backblaze - Garage Backups"
      }
    }

    # The harness reads this key as env vars, so a rotation needs a restart.
    "mirceanton-harness-attachments" = {
      capabilities  = ["readFiles", "writeFiles", "deleteFiles", "listFiles"]
      bucket_name   = "mirceanton-harness-attachments"
      rotation_days = 180
      onepassword = {
        vault = "kubernetes-home-ops-cloud"
        item  = "Backblaze - Harness Attachments"
      }
    }

    "tfstate-mikrotik-terraform" = {
      capabilities  = local.full
      bucket_name   = "tfstate-mikrotik-terraform"
      rotation_days = 7
      onepassword = {
        vault = "mikrotik-terraform-cloud"
        item  = "Backblaze B2 State"
      }
    }
    "tfstate-truenas-terraform" = {
      capabilities  = local.full
      bucket_name   = "tfstate-truenas-terraform"
      rotation_days = 7
      onepassword = {
        vault = "truenas-terraform-cloud"
        item  = "Backblaze B2 State"
      }
    }
  }
}
