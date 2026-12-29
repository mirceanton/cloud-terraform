# Terragrunt: Cloud Resources

OpenTofu configurations for the cloud services I use, orchestrated via Terragrunt.

The repo manages my DNS, email and object storage. It also creates the scoped credentials that my other repos and clusters need for those services, rotates them, and hands them over through 1Password.

## What it manages

| Unit | Module | Resources |
|---|---|---|
| [`backblaze`](infrastructure/backblaze/terragrunt.hcl) | [`backblaze`](modules/backblaze) | B2 buckets for backups, Obsidian sync, attachments and the OpenTofu state of other repos, with their application keys |
| [`cloudflare/zones/mirceanton.com`](infrastructure/cloudflare/zones/mirceanton.com/terragrunt.hcl) | [`cloudflare-dns-zone`](modules/cloudflare-dns-zone) | DNS records and HTTPS settings of my main domain |
| [`cloudflare/zones/mirceaanton.com`](infrastructure/cloudflare/zones/mirceaanton.com/terragrunt.hcl) | [`cloudflare-dns-zone`](modules/cloudflare-dns-zone) | DNS records of my secondary domain, which redirects to the main one |
| [`cloudflare/tokens`](infrastructure/cloudflare/tokens/terragrunt.hcl) | [`cloudflare-account-token`](modules/cloudflare-account-token) | Short-lived API tokens, mostly for DNS and ACME challenges |
| [`cloudflare/r2`](infrastructure/cloudflare/r2/terragrunt.hcl) | [`cloudflare-r2`](modules/cloudflare-r2) | R2 buckets with their custom domains and S3 credentials |
| [`migadu`](infrastructure/migadu/terragrunt.hcl) | [`migadu`](modules/migadu) | Mailboxes, aliases and send-as identities on `mirceanton.com` |

`cloudflare/tokens` and `cloudflare/r2` read zone IDs from the zone units, so Terragrunt applies the zones first.

## Layout

```text
├── root.hcl         # remote state, included by every unit
├── infrastructure/  # one Terragrunt unit per service: what exists
├── modules/         # reusable OpenTofu modules: how it is created
└── .env.1pass       # 1Password references for every variable a run needs
```

Most changes only touch the `inputs` of a unit. Every option is described in the `variables.tofu` of its module.

The state is in a Backblaze B2 bucket, `tfstate-cloud-terraform`, with one file per unit. That bucket and its key are not managed here, because this repo needs them to run.

## Credentials

```mermaid
flowchart LR
    input[("1Password<br/>cloud-terraform")] -->|provider credentials| repo["this repo"]
    repo -->|manages| cloud["Backblaze, Cloudflare, Migadu"]
    repo -->|generated credentials| output[("1Password<br/>*-cloud vaults")]
    output --> consumers["clusters and sibling repos"]
```

The admin credentials for each provider are created by hand and live in the `cloud-terraform` vault. Everything generated from them goes to the vault of whoever uses it:

| Vault | Used by |
|---|---|
| `kubernetes-home-ops-cloud` | [`home-ops`](https://github.com/mirceanton/home-ops) |
| `kubernetes-utils-cloud` | [`admin-ops`](https://github.com/mirceanton/admin-ops) |
| `kubernetes-public-cloud` | [`public-ops`](https://github.com/mirceanton/public-ops) |
| `mikrotik-terraform-cloud` | [`mikrotik-terraform`](https://github.com/mirceanton/mikrotik-terraform) |
| `truenas-terraform-cloud` | [`truenas-terraform`](https://github.com/mirceanton/truenas-terraform) |
| `cloud-terraform-generated` | Me: personal mailboxes and Obsidian sync |

Don't edit the generated items, because an apply overwrites them.

### Rotation

Each credential has a `rotation_days`. Once that has passed, the next apply replaces the credential and updates its 1Password item, so **rotation only happens if applies keep running**.

- **Cloudflare tokens** also expire, after `validity_days`. The ones in `cloudflare/tokens` rotate after 5 days and expire after 7, so if applies stop for longer than that, they stop working.
- **Backblaze keys and Migadu passwords** don't expire, but the old one stops working as soon as it is replaced. Use a long interval for anything that can't pick up a new value by itself.

## CI/CD

[gruntled](https://github.com/mirceanton/gruntled) runs Terragrunt from the utils cluster:

- It plans pull requests.
- It applies `main` on every push that changes `root.hcl`, `infrastructure/` or `modules/`.
- It also applies `main` twice a day to rotate credentials, and checks for drift an hour later.

On GitHub it only shows change counts, a risk level and a link: full plans and errors stay in its [private UI](https://gruntled.admin.mirceanton.com/cloud-terraform).

It is deployed from [`admin-ops`](https://github.com/mirceanton/admin-ops/tree/main/apps/gruntled). Its secrets there have to match [`.env.1pass`](.env.1pass), so change both together.

GitHub Actions only lints. Renovate updates the providers, tools and actions.

## Running it locally

You need [mise](https://mise.jdx.dev), the [1Password CLI](https://developer.1password.com/docs/cli/) and access to the vaults above.

```sh
mise trust
mise install
```

The 1Password provider needs its own login, which is not in `.env.1pass`. Set either `OP_CONNECT_HOST` and `OP_CONNECT_TOKEN`, or `OP_SERVICE_ACCOUNT_TOKEN`. Then plan everything:

```sh
op run --env-file=.env.1pass -- terragrunt run --all -- plan
```

Or a single unit:

```sh
op run --env-file=.env.1pass -- terragrunt run --working-dir infrastructure/migadu -- plan
```

Leave applying to gruntled: merge to `main` instead.

Before you push, format and lint everything:

```sh
task lint
```

## Common changes

- **Add a DNS record:** add an entry to `records` in the unit of the zone.
- **Add a bucket:** add it to `buckets` in `backblaze` or `cloudflare/r2`. For B2, add a key scoped to it under `keys`.
- **Add a Cloudflare token:** add it to `tokens` in `cloudflare/tokens`, with the fewest permission groups and zones that work.
- **Add a mailbox:** add it to `mailboxes` in `migadu`. To send from another address, use an identity: aliases only receive.
- **Hand a credential to another repo:** set `onepassword.vault` and `onepassword.item`. The vault has to exist already.
- **Add a new secret input:** add it to `.env.1pass` and to gruntled's `ExternalSecret` in `admin-ops`.

## License

[MIT](LICENSE)
