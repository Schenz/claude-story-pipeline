# Cloud infrastructure: AWS or Azure

The core has no cloud in it. If the repository holds infrastructure code, add it as **one more project** with three
choices: the IaC tool (a preset), the infra agent, and guard patterns that keep deploys out of agent sessions. Nothing
here ever deploys: the pipeline merges, and your CD system deploys from the base branch.

## Pick a column

| | AWS | Azure | Either / other |
|---|---|---|---|
| IaC preset | `aws-cdk` (CDK in TypeScript) | `azure-bicep` | `terraform` (or OpenTofu) |
| Example agent | `examples/agents/sp-infra-aws.md` | `examples/agents/sp-infra-azure.md` | copy either, swap the cloud rules |
| Evidence a task attaches | `cdk synth` + template assertions, `cdk diff` | `az bicep build`, PSRule, `what-if` | `terraform validate`, `terraform test`, `plan` |
| Guard refuses (preset) | `cdk deploy/destroy/bootstrap`, CloudFormation writes | `az deployment … create/delete`, `az group create/delete`, `azd up/deploy/provision/down` | `terraform apply/destroy/import`, `state rm/mv/push` |
| Read-only calls an agent may make, if asked | `aws … describe-*`, `get-*`, `list-*` | `az … show`, `az … list`, `az deployment group what-if` | `terraform plan` |
| Identity model the agent guards | IAM policies, least privilege, `grant*` helpers | RBAC role assignments at narrowest scope, managed identities | the provider's |

All three presets set `RED=0`: infra tasks run in build mode (assertion first, then the change, in one dispatch). A
stub in a stack breaks every synth or plan at once, which proves nothing about the criterion.

## AWS

```bash
sp_project infra infra aws-cdk             # CDK app with its own package.json in infra/
SP_INFRA_AGENT=sp-infra-aws
```

Then `cp examples/agents/sp-infra-aws.md ~/.claude/agents/`.

- **CloudFormation without CDK:** use the `terraform` preset's shape with `cfn-lint` as `LINT_CMD`,
  `aws cloudformation validate-template` (read-only, needs credentials) or `cfn-lint` as `TYPECHECK_CMD`, and
  template tests (`taskcat` or snapshot tests) as `TEST_RELATED_CMD`. The `aws-cdk` preset's CloudFormation guard
  patterns still apply. Copy them with `sp_guard_deny` lines.
- **Terraform on AWS:** `sp_project infra infra terraform`, and keep `sp-infra-aws` as the agent. Its IAM and
  target-identifier rules hold; the evidence becomes `terraform test` and `plan`.
- **Credentials:** agents run with your shell's AWS profile. Prefer a read-only profile for agent sessions
  (`AWS_PROFILE=readonly claude`), so a guard pattern you missed can't change anything either.

## Azure

```bash
sp_project infra infra azure-bicep         # .bicep / .bicepparam files in infra/
SP_INFRA_AGENT=sp-infra-azure
```

Then `cp examples/agents/sp-infra-azure.md ~/.claude/agents/`.

- **Template tests:** Bicep has no built-in test runner. Pick one and set `TEST_RELATED_CMD`: PSRule for Azure
  (`Invoke-PSRule -InputPath <files> -Module PSRule.Rules.Azure` via `pwsh`), or a checked-in `what-if` snapshot per
  environment compared in CI. Without either, the verifier checks format, lint and build only.
- **Terraform on Azure (azurerm):** `sp_project infra infra terraform`, with `sp-infra-azure` as the agent.
- **ARM JSON:** treat it like Bicep with `az bicep decompile` once, or lint it with the ARM TTK as `LINT_CMD`.
- **Credentials:** agents run with your `az login`. Prefer a Reader-role account or subscription context for agent
  sessions, so a missed guard pattern can't change anything.

## Neither

No infra project, no cloud preset: the guard's deploy patterns aren't loaded, and nothing in the core assumes a
cloud. If the repo deploys some other way (Kubernetes manifests, Helm, Ansible), add your own guard patterns in
`config.sh`:

```bash
sp_guard_deny '(^|[[:space:]/])kubectl[[:space:]]+(apply|delete|replace|patch|scale)([[:space:]]|$)'
sp_guard_deny '(^|[[:space:]/])helm[[:space:]]+(install|upgrade|uninstall|rollback)([[:space:]]|$)'
```

## Both, or several environments

Two infra projects work like any two projects (`sp_project aws infra/aws terraform`,
`sp_project azure infra/azure azure-bicep`), each with its own agent. Per-environment values (dev, staging, prod) are
not projects: they're parameters inside one project, and both infra agents treat production values as owner
decisions that need a ruling on the issue.

## What to add to CLAUDE.md

The infra agent reads the repo's `CLAUDE.md` first. Put the facts it can't infer there:
- the environments and which branch deploys to which;
- accounts or subscriptions **by role** ("the dev account"), not by ID, if the repo is public;
- version pins that must move together;
- any resource that must never change without an owner (a production database, a DNS zone);
- how the team reviews infra diffs (who signs off on a plan or `what-if`).

## Writing your own infra agent

Start from the example closest to your cloud; [agents.md](agents.md) has the contract. The parts worth keeping in
any cloud: test first against synthesized output, least privilege, target identifiers changed last and called out,
production values only by recorded decision, read-only calls only, and no secrets printed.
