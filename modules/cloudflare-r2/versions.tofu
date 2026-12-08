terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "5.30.0"
    }
    time = {
      source  = "hashicorp/time"
      version = "0.14.2"
    }
    onepassword = {
      source  = "1Password/onepassword"
      version = "3.5.0"
    }
  }
}
