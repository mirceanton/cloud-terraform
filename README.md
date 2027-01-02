<div align="center">

# Cloud Resources - OpenTofu

![OpenTofu](https://img.shields.io/badge/opentofu-FFDA18?logo=opentofu&logoColor=black)
![Renovate](https://img.shields.io/badge/renovate-enabled-1A1F6C?logo=renovatebot&logoColor=white)
![License](https://img.shields.io/github/license/mirceanton/cloud-terraform)

The cloud services behind my homelab as code, written in [OpenTofu](https://opentofu.org/), orchestrated by [Terragrunt](https://terragrunt.gruntwork.io/) and applied by [gruntled](https://github.com/mirceanton/gruntled).

</div>

## 🎯 Scope

This repository manages my DNS, email and object storage. It also creates the credentials that my clusters and other repositories need for those services, rotates them, and hands them over through 1Password.

| Service           | What is managed                                                                               | Unit in [`infrastructure`](infrastructure)                    |
| ----------------- | --------------------------------------------------------------------------------------------- | ------------------------------------------------------------- |
| **Cloudflare**    | DNS records of `mirceanton.com` and `mirceaanton.com`, HTTPS settings of the former           | [`cloudflare/zones`](infrastructure/cloudflare/zones)         |
|                   | Short-lived API tokens, mostly for DNS and certificates                                       | [`cloudflare/tokens`](infrastructure/cloudflare/tokens)       |
|                   | R2 buckets, with their custom domains and credentials                                         | [`cloudflare/r2`](infrastructure/cloudflare/r2)               |
|                   | The client certificate Cloudflare shows to the public cluster                                 | [`cloudflare/origin-pull`](infrastructure/cloudflare/origin-pull) |
| **Backblaze B2**  | Buckets for backups, Obsidian sync, attachments and OpenTofu state, with their keys           | [`backblaze`](infrastructure/backblaze)                       |
| **Migadu**        | Mailboxes, aliases, and send-as and login identities on `mirceanton.com`                             | [`migadu`](infrastructure/migadu)                             |

Some things are still set by hand:

- the Cloudflare zones themselves, which are only looked up here
- the rule that redirects `mirceaanton.com` to `mirceanton.com`; only its DNS records are here
- the bucket with this repository's own state, and the admin credentials for each service
- the 1Password vaults

## 🔑 Credentials

```mermaid
flowchart LR
    IN[("1Password<br/>cloud-terraform")] -->|admin credentials| REPO["cloud-terraform"]
    REPO --> CLOUD["Cloudflare, Backblaze, Migadu"]
    REPO -->|generated credentials| OUT[("1Password<br/>one vault per consumer")]
    OUT --> USERS["Clusters and other repos"]
```

Every generated credential goes to the vault of whatever uses it:

| Vault                       | Used by                                                                  |
| --------------------------- | ------------------------------------------------------------------------ |
| `kubernetes-home-ops-cloud` | [`home-ops`](https://github.com/mirceanton/home-ops)                     |
| `kubernetes-utils-cloud`    | [`admin-ops`](https://github.com/mirceanton/admin-ops)                   |
| `kubernetes-public-cloud`   | [`public-ops`](https://github.com/mirceanton/public-ops)                 |
| `mikrotik-terraform-cloud`  | [`mikrotik-terraform`](https://github.com/mirceanton/mikrotik-terraform) |
| `truenas-terraform-cloud`   | [`truenas-terraform`](https://github.com/mirceanton/truenas-terraform)   |
| `cloud-terraform-generated` | Me: personal mailboxes and Obsidian sync                                 |

They are replaced by the first apply after their `rotation_days` have passed, and the old one stops working right away:

| Credential                       | Rotated after    |
| -------------------------------- | ---------------- |
| Cloudflare API tokens            | 5 days           |
| R2 credentials                   | 30 days          |
| Backblaze keys                   | 7 to 180 days    |
| Migadu passwords of bots         | 30 days          |
| Migadu passwords of my mailboxes | 1 year or longer |

The certificate Cloudflare shows to the public cluster is also replaced, 60 days before it expires, but without a gap.

## 📁 Repository Structure

```text
cloud-terraform/
├── infrastructure/     # Terragrunt units: real values, one state file each
│   ├── backblaze/
│   ├── cloudflare/
│   │   ├── origin-pull/
│   │   ├── r2/
│   │   ├── tokens/
│   │   └── zones/      # One unit per domain, named after it
│   └── migadu/
├── modules/            # The OpenTofu modules behind the units
├── root.hcl            # Remote state in a Backblaze B2 bucket, shared by all units
├── .env.1pass          # 1Password references for the credentials, no actual secrets
└── .taskfiles/         # Task definitions
```

## 🔄 How Changes Are Deployed

```mermaid
flowchart LR
    PR["Pull request"] --> Plan["Lint + gruntled plan"]
    Plan --> Main["Merge to main"]
    Main --> Apply["gruntled apply"]
    Apply --> Cloud["Cloud services"]
    Apply --> OP[("1Password")]
```

[gruntled](https://github.com/mirceanton/gruntled), my own GitOps runner for Terragrunt, handles all of this for me. It plans every pull request that changes the infrastructure and applies `main` after a merge. It also applies `main` on a schedule, which is what rotates the credentials, and checks for drift.

On GitHub it only shows a summary of the changes and a risk level, so full plans never end up in public logs. GitHub Actions only runs the linters.

## 🛠 Working in This Repository

[mise](https://mise.jdx.dev/) installs all the tools except the [1Password CLI](https://developer.1password.com/docs/cli/), which is only needed to plan by hand:

```sh
mise install
```

| Command           | What it does                                                |
| ----------------- | ----------------------------------------------------------- |
| `task`            | Lists all tasks                                             |
| `task lint`       | Checks the workflows, then formats YAML and HCL files       |
| `task lint:check` | Checks without changing anything; CI runs this on each push |

To plan every unit by hand:

```sh
op run --env-file=.env.1pass -- terragrunt run --all -- plan
```

This also needs `OP_CONNECT_HOST` and `OP_CONNECT_TOKEN`, which are not in `.env.1pass`.

## 📜 License

[MIT](LICENSE)
