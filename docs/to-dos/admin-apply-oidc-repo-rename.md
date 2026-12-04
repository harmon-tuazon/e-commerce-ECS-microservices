# Admin-apply the OIDC trust update after the repo rename

- **Status:** Done (2026-12-04)
- **Owner:** AWS admin — whoever holds the admin console user from [PRD platform/0007](../action_plan/platform/0007-dynamodb-console-users.md). Console access is sufficient (steps below use CloudShell).
- **When:** **BEFORE** merging the `fix/oidc-repo-rename` PR — and before any other PR can pass CI or any merge can deploy. Until this is applied, every CI plan and every CD run fails at the AWS login step.
- **Source:** the GitHub repo rename `SOA_Final_Project` → `e-commerce-ECS-microservices`, fixed in the `fix/oidc-repo-rename` PR ([`terraform/variables.tf`](../../terraform/variables.tf) `github_repo` default).
- **Verification:** the *Terraform fmt / validate / plan* check on the `fix/oidc-repo-rename` PR gets past **Configure AWS credentials** without `Not authorized to perform sts:AssumeRoleWithWebIdentity`.

> **Done (2026-12-04):** applied locally with admin credentials (not CloudShell). **Deviation:** the first two applies used the plain renamed name, then a value missing the owner ID — both failed CI, because GitHub had switched this repo to the immutable `sub` format. The third apply (`harmon-tuazon@127283161/e-commerce-ECS-microservices@1297540428`) matched, and CI on PR #36 passed the AWS login step.

## What broke

Both pipeline roles trust GitHub's OIDC token only when its `sub` claim names this repo
([`terraform/iam.tf`](../../terraform/iam.tf)):

| Role | Trusted `sub` |
| --- | --- |
| `soa-deployer` (CD) | `repo:<github_repo>:ref:refs/heads/main` |
| `soa-ci-plan` (CI) | `repo:<github_repo>:pull_request` |

Two things changed at once, and AWS refused both roles (first seen on PR #35):

1. **The repo was renamed.** The trust policies still named `harmon-tuazon/SOA_Final_Project`.
2. **GitHub switched this repo to the "immutable subject" `sub` format**, which embeds the owner and
   repo **IDs** alongside their names. The token's `sub` is now:
   ```
   repo:harmon-tuazon@127283161/e-commerce-ECS-microservices@1297540428:pull_request
   ```
   — not `repo:harmon-tuazon/e-commerce-ECS-microservices:pull_request`. The first fix attempt
   (new name only) applied cleanly but still failed for this reason. Check the live format with:
   ```bash
   gh api repos/harmon-tuazon/e-commerce-ECS-microservices/actions/oidc/customization/sub
   ```
   (`sub_claim_prefix` is the part before `:pull_request` / `:ref:…`.)

The fix sets `github_repo` to the immutable form,
`harmon-tuazon@127283161/e-commerce-ECS-microservices@1297540428`, so `repo:${var.github_repo}:…` in
`iam.tf` produces the exact `sub` GitHub sends. The IDs are public GitHub identifiers, not secrets.

## Why this can't be automated

The identity foundation in `terraform/` root is human-applied by design
([ADR 0002](../architecture/decisions/0002-terraform-configuration-topology.md)) — `soa-deployer` cannot
modify its own trust policy. And here the pipeline can't even authenticate, so a human apply is the
only path.

## Steps (AWS CloudShell — console-only)

1. Push the `fix/oidc-repo-rename` branch to GitHub first (the clone below needs it).
2. Sign in to the AWS console **as the admin console user** and open **CloudShell**.
3. Install Terraform if it isn't already in `~/bin` from a previous to-do (root requires `>= 1.10`):
   ```bash
   TF_VER=1.10.5
   curl -sLo tf.zip "https://releases.hashicorp.com/terraform/${TF_VER}/terraform_${TF_VER}_linux_amd64.zip"
   unzip -o tf.zip -d ~/bin && rm tf.zip && terraform -version
   ```
4. Clone the fix branch:
   ```bash
   git clone -b fix/oidc-repo-rename https://github.com/harmon-tuazon/e-commerce-ECS-microservices.git
   cd e-commerce-ECS-microservices/terraform
   ```
5. Init against the state bucket (the repo's `TF_STATE_BUCKET` Actions variable):
   ```bash
   terraform init -backend-config="bucket=<the tfstate bucket name>"
   ```
6. Plan and **read it before applying**. It must show **exactly two in-place updates** — the
   `assume_role_policy` of `aws_iam_role.deployer` and `aws_iam_role.ci_plan`, each swapping the repo
   name — and **0 to add, 0 to destroy**. Anything else: STOP and raise it.
   ```bash
   terraform plan
   ```
7. Apply:
   ```bash
   terraform apply
   ```
8. Re-run the failed check on the fix PR (**Re-run failed jobs** in GitHub Actions) and confirm it passes
   the AWS login step. Then mark this to-do **Done** (date it) and move its line to the Done section of
   [README.md](README.md).

## Avoiding a repeat

The immutable `sub` still contains the owner and repo **names**, so a future rename or transfer breaks
the trust the same way. If renames are likely, match on the IDs only — e.g. `StringLike` on
`repo:*@127283161/*@1297540428:pull_request` — a separate, deliberate change to both trust policies.
Whenever CI fails with `Not authorized to perform sts:AssumeRoleWithWebIdentity`, compare the
`gh api …/oidc/customization/sub` output with the live trust policy first.
