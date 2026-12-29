# Terragrunt: Cloud Resources

OpenTofu configurations for various cloud services I use, orchestrated via Terragrunt.

## CI/CD

[gruntled](https://github.com/mirceanton/gruntled) runs Terragrunt from the utils cluster. It plans pull requests, applies `main` and checks for drift. On GitHub it only shows change counts, a risk level and a link: full plans and errors stay in its [private UI](https://gruntled.admin.mirceanton.com/cloud-terraform).

It is deployed from [`admin-ops`](https://github.com/mirceanton/admin-ops/tree/main/apps/gruntled). Its secrets there have to match [`.env.1pass`](.env.1pass), so change both together.

GitHub Actions lints every push, and runs the module tests (`task test`) when a module changes. To plan by hand, load the variables from `.env.1pass` and run `terragrunt run --all -- plan`.
