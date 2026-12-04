# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Status

The microservices platform is **built and deployable**: the `order`, `product`, and `user` services (ECS Fargate) plus a `notification-worker` Lambda, all provisioned by Terraform and shipped by GitHub Actions. The billable edge is torn down between sessions, so the account normally sits at ~$0 (see [ADR 0003](docs/architecture/decisions/0003-base-edge-split.md)).

The repository is now **repurposed as a personal DevOps home lab** — no longer just the original SOA course deliverable, but a standing environment for practicing the DevOps skills it already exercises. Decisions are recorded as ADRs under [docs/architecture/decisions/](docs/architecture/decisions/); verify a path/command exists before relying on it.

## What this is

A **personal DevOps home-lab environment on AWS**, repurposed from an SOA course project and built on **three pillars**, all exercised in one reusable account:

1. **Infrastructure as Code — Terraform.** Every cloud resource is declared in code and split by lifecycle so the billable parts can be destroyed to ~$0 between sessions (see [ADR 0002](docs/architecture/decisions/0002-terraform-configuration-topology.md), [ADR 0003](docs/architecture/decisions/0003-base-edge-split.md)).
2. **Microservices on ECS — a hybrid of containers and event-driven serverless.**
   - **Synchronous microservices** run as Docker containers on **Amazon ECS (Fargate)** behind a single **Application Load Balancer (ALB)**.
   - **Asynchronous / decoupled work** runs on **AWS Lambda**, triggered through **Amazon SQS**, fanning out via **SNS** (e.g. notifications/email).
3. **Linux administration — hands-on labs.** A gitignored, single-owner runbook track under [`linux-labs/`](linux-labs/) for practicing real Linux/sysadmin on disposable hosts — the layer Fargate abstracts away, practiced deliberately (see the dedicated section below).

Container images are published to **Amazon ECR**; the build/test/deploy flow runs through **GitHub Actions**. This file describes the **framework and conventions**, not the application's business rules.

Two constraints shape every decision, and they hold across all three pillars (see ADR 0001):
- **Stay cheap and disposable.** Only ECS + ALB and the Linux lab's EC2 host cost real money; the async branch (SQS/Lambda/SNS), DynamoDB, SSM, and the Cloud Map namespace are free-tier. Public subnets avoid a NAT gateway, a single shared ALB is used, WSL2 is free, and `terraform destroy` returns spend to ~$0 between sessions — for both `app-edge` and the lab host.
- **Least-privilege posture.** Separate, scoped IAM identities for the pipeline vs. the running workloads; no long-lived cloud credentials in the repo.

## Target repository layout

```
SOA_Final_Project/
├── .github/workflows/
│   ├── ci.yml          # lint, test, terraform validate/plan, docker build — runs on PRs
│   └── cd.yml          # build+push to ECR, package Lambdas, terraform apply, deploy — on push to main
├── services/           # ECS Fargate microservices (order, product, user; source + Dockerfile + tests)
├── functions/          # Lambda functions (notification-worker; handler + tests)
├── frontend/           # React SPA (served as S3 static content)
├── docker-compose.yml  # local multi-service dev / testing (+ DynamoDB Local)
├── terraform/          # separate configs/states by lifecycle — see ADR 0002 / ADR 0003
│   ├── bootstrap/      #   state-bucket config — applied once by hand, never destroyed
│   ├── *.tf            #   ROOT = identity foundation (permanent, human-applied):
│   │                   #   GitHub OIDC provider, soa-deployer + soa-ci-plan roles, soa-boundary
│   ├── app-base/       #   permanent + FREE: network, ECS cluster, IAM, DynamoDB tables,
│   │                   #     Cognito, SQS/SNS/Lambda, Cloud Map namespace, observability
│   └── app-edge/       #   destroyable + BILLABLE: ALB + ECS services — `destroy`ed to ~$0 between sessions
├── docs/               # structured documentation (architecture / action_plan / operations / to-dos)
├── linux-labs/         # GITIGNORED, single-owner: hands-on Linux-admin runbooks + a disposable
│                       #   `lab-host/` Terraform config (Rocky EC2). Not part of the deployed app.
└── README.md
```

## Architecture (big picture)

Three zones: **GitHub** (code + CI/CD), the **AWS account** (all runtime resources), and **external actors/services** (users, and third-party integrations).

- **Frontend:** a React SPA served as **S3 static content**. **Auth:** Amazon Cognito.
- **Sync compute:** ECS Fargate services behind an **ALB**. ECS handles service discovery (**Service Connect / Cloud Map**), scaling (**Service Auto Scaling**), and rolling deployments.
- **Async compute:** an ECS service publishes to **SQS**; a **Lambda** worker consumes it and fans out via **SNS**. Sync services never block on async work.
- **Images:** Amazon ECR (one repo per service or shared). **Images are tagged by git commit SHA** — never deploy `:latest`.
- **Data:** **DynamoDB**, a separate table set per service — polyglot persistence, no shared database between services, scales to zero.
- **Secrets & config:** services read all config/secrets from the environment, sourced from **SSM Parameter Store** (free) / Secrets Manager — never from source, the image, or committed env files.
- **Identity:** separate least-privilege IAM roles for the pipeline vs. each workload (per-service **ECS task roles**, Lambda execution roles). Compromise of one does not grant another's access.
- **Observability:** Amazon CloudWatch metrics/alarms and CloudWatch Logs; a cost budget/alert to guard spend.

Pick a single AWS region and keep all resources in it to keep inter-service transfer free; the region is a one-variable change in Terraform. ECS tasks run in **public subnets (no NAT gateway)** with tight security groups — a deliberate cost trade.

## Infrastructure: Terraform

Everything is provisioned through Terraform — nothing is clicked together in the console. Terraform is split into **four separate configs, each with its own state, by lifecycle** (see [ADR 0002](docs/architecture/decisions/0002-terraform-configuration-topology.md) and the base/edge split in [ADR 0003](docs/architecture/decisions/0003-base-edge-split.md)):

- **`terraform/bootstrap/`** — the remote-state S3 bucket. Applied once by hand; **never destroyed**.
- **`terraform/` (root) — the identity foundation** (GitHub OIDC provider, `soa-deployer` + `soa-ci-plan` roles, `soa-boundary`). **Free and permanent**, and **human-applied** — the deployer can't modify its own IAM, so identity changes need a local `terraform apply` with admin creds. **Not** part of routine teardown.
- **`terraform/app-base/` — the permanent, FREE app foundation** (VPC, ECS cluster, IAM, DynamoDB tables, Cognito, SQS/SNS/Lambda, Cloud Map namespace, observability). Pipeline-applied; **kept standing** so data and accounts survive an edge teardown.
- **`terraform/app-edge/` — the destroyable, BILLABLE tier** (ALB + ECS services + per-service workload roles). Pipeline-applied and split into small single-purpose modules. **This is the config `terraform destroy`ed between sessions** to return spend to ~$0.

  (The `linux-labs/lab-host/` Terraform is a separate, personal, gitignored config — same destroy-when-idle discipline, not part of the pipeline.)

- **Remote state** for each config lives in the shared **versioned S3 bucket** (distinct keys) with **native state locking** (`use_lockfile = true`, Terraform ≥ 1.10; `backend.tf`). Locking prevents concurrent runs from corrupting state; versioning lets you roll back a bad apply.
- Common commands: `terraform init`, `terraform fmt`, `terraform validate`, `terraform plan`, `terraform apply`, run from the relevant config dir. **`terraform destroy` targets `terraform/app-edge/`** — tearing down the billable tier between sessions is expected; `app-base`, the identity foundation, and the state bucket are deliberately left standing.

## CI/CD: GitHub Actions

Two workflows, gated by branch:

- **`ci.yml` (on pull request)** — must pass before merge: per-service lint + tests (unit + integration), Docker build (services) / package (functions), and `terraform fmt`/`validate`/`plan` on **`terraform/app-base/` and `terraform/app-edge/`** (keyless OIDC as the read-only `soa-ci-plan` role).
- **`cd.yml` (on push to `main`)** — authenticate to AWS (keyless OIDC as `soa-deployer`) → build each service image tagged with `$GITHUB_SHA` → push to ECR → package Lambda functions → `terraform apply` on **`terraform/app-base/` then `terraform/app-edge/`** → deploy services to ECS (`aws ecs update-service` / new task definition) and publish new Lambda versions → smoke-test → complete the rollout. (The identity foundation in `terraform/` root is human-applied, not touched by the pipeline.)

**Deployment strategy (rolling / built-in rollback):** ECS performs a rolling update (new task set brought up and health-checked behind the ALB before the old one drains); a failed health check stops the rollout on the last good task definition. Because images are SHA-tagged, rollback is a redeploy of the previous known-good task definition.

**Keyless auth (GitHub OIDC → AWS IAM):** the pipeline stores **no long-lived AWS keys**. GitHub issues a short-lived OIDC token per run; an AWS IAM role trusts that token and is assumed for a few minutes (`AssumeRoleWithWebIdentity`). Only **non-sensitive identifiers** (role ARN, region, account/registry, cluster/service names) are stored as GitHub Actions *variables*. Do not introduce long-lived IAM user access keys into repo secrets — that is the exact risk this design eliminates.

## Application stack

Container-first microservices and event-driven functions:

- **`services/` (ECS Fargate):** each service reads all config/secrets from the environment, connects only to its own DynamoDB tables, and exposes a RESTful API. Independently buildable, testable, deployable; ships a Dockerfile (small, multi-stage, non-root, health endpoint).
- **`functions/` (Lambda):** event-driven workers (e.g. SQS-triggered). Small, single-purpose handlers; no HTTP server.

Language and framework per service follow the specs/ADRs under `docs/` — keep each unit small, single-purpose, and cloud-native. Every behavioural change ships with tests (unit / integration / e2e). Delegate application work to the `app-engineer` agent.

**The golden path.** New services are scaffolded from `services/_template/` — usually via the **`/new-service`** command ([`.claude/commands/new-service.md`](.claude/commands/new-service.md)), which interviews the developer, generates a per-service PRD, and (on approval) scaffolds the app **plus** its `data`/`ecs-service` Terraform blocks. Every service must follow the binding **[`.claude/rules/service-contract.md`](.claude/rules/service-contract.md)** (config from env, `/health`, own DynamoDB table, boundary-scoped task role, standard naming). The CI/CD pipeline auto-discovers services under `services/*` (skipping `_template`).

**Build the app to its spec, not from scratch.** The services, APIs, data model, and behaviour follow the specs under `docs/architecture/`.

## Linux administration home lab

The third pillar. [`linux-labs/`](linux-labs/) is a **gitignored, single-owner** track of hands-on Linux/sysadmin runbooks — the layer ECS Fargate hides, practiced deliberately. It reuses this same AWS account and the same Terraform + tear-down discipline; it is **not** part of the deployed application and is never referenced by the pipeline.

- **Spine:** RHCSA objectives (RHEL family). Every runbook ends with the small set of **Ubuntu deltas**, so the skill transfers to both major distro families.
- **Two disposable environments:** **Ubuntu in WSL2** (local, $0) for foundations, and a **Rocky Linux 9 EC2 host** for the real-machine labs (disks/LVM, host networking, firewalld, SELinux, boot/kernel). The lab host is its own tiny Terraform config in `linux-labs/lab-host/` on the account's **default VPC** — created, used, then `terraform destroy`ed back to ~$0, exactly like `app-edge`.
- **Format:** each runbook is objective → tasks → verification → break-it/fix-it → cleanup → **cost note** → Ubuntu deltas → check-yourself. [`linux-labs/README.md`](linux-labs/README.md) holds the ordered plan (00–16), ending in a capstone that runs the project's own services on the self-managed host and contrasts it with Fargate.
- **Cost rule holds here too:** every lab returns to ~$0 — WSL2 is free, and any EC2 / EBS / snapshot resources are torn down when the lab ends.

## Documentation

All project documentation lives under `docs/` with a fixed taxonomy (architecture / action_plan / operations). The full rule is in [`.claude/rules/documentation.md`](.claude/rules/documentation.md) — read it before writing docs. Update docs in the same change that alters behaviour; record significant decisions as ADRs under `docs/architecture/decisions/`. Delegate documentation creation, restructuring, and audits to the `documentation-keeper` agent.

Substantial work (provisioning resources, standing up a pipeline stage, scaffolding a service, teardown) gets an **approved PRD** under `docs/action_plan/` **before execution** — see [`.claude/rules/action-plan.md`](.claude/rules/action-plan.md).

## Conventions & guardrails

- Keep the environment **cheap and disposable.** No always-on resources without a design reason (no NAT gateway, no idle load balancers beyond the single shared ALB, no oversized tasks); prefer free-tier services and tear down **`terraform/app-edge/`** (and any **`linux-labs/lab-host/`**) with `terraform destroy` when idle (the identity foundation and state bucket stay standing — see ADR 0002 / ADR 0003).
- Keep **databases private** (not publicly exposed) and keep **pipeline and workload IAM identities separate and least-privilege**.
- Tag images by commit SHA; never deploy `:latest`.
