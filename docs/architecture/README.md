# Architecture

How the system is shaped and what it does: component responsibilities, service interactions, data/request flows, network boundaries, and the requirements (functional + NFRs) it must meet.

- **What goes here:** `overview.md`, service-interaction diagrams, network boundaries, use cases, business rules, NFRs.
- **Decisions:** significant, one-off decisions are recorded as immutable ADRs in [decisions/](decisions/) — not in the living docs here.
- **Rule of thumb:** document *why* and *how it fits*; point to Terraform/manifests/source for concrete values that drift (tiers, counts, IDs).

## Documents

- [overview.md](overview.md) — system shape, starting with the network foundation (VPC, public subnets, no-NAT design). Grows as services land.

## Decisions

- [decisions/](decisions/) — immutable ADRs. See [decisions/README.md](decisions/README.md) for the index.
