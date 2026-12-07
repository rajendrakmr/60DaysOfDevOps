# Terraform Learning Path

A hands-on curriculum for learning Terraform, from your first resource to scanning infrastructure code in CI. Each module pairs the concepts you need with a lab that applies them.

## Table of Contents

- [Prerequisites](#prerequisites)
- [Curriculum Overview](#curriculum-overview)
- [Suggested Repository Layout](#suggested-repository-layout)
- [Module 1: Core Concepts](#module-1-core-concepts)
- [Module 2: Language Fundamentals](#module-2-language-fundamentals)
- [Module 3: Dependencies and Repetition](#module-3-dependencies-and-repetition)
- [Module 4: State Management](#module-4-state-management)
- [Module 5: Modules and Environments](#module-5-modules-and-environments)
- [Module 6: Core Workflow](#module-6-core-workflow)
- [Module 7: CI/CD and Governance](#module-7-cicd-and-governance)
- [Module 8: Advanced Topics and Testing](#module-8-advanced-topics-and-testing)
- [Module 9: Security](#module-9-security)
- [Command Cheat Sheet](#command-cheat-sheet)
- [Best Practices](#best-practices)
- [Further Reading](#further-reading)

## Prerequisites

- Terraform (or OpenTofu) installed: `terraform version`
- A cloud account with credentials configured (AWS is used in examples; Azure and GCP work the same way)
- Git and a GitHub account (needed from Module 7)
- Basic command-line and JSON/YAML familiarity

> **Cost warning:** Labs create real cloud resources. Use a sandbox account, set a budget alert, and run `terraform destroy` when you finish each lab.

## Curriculum Overview

| # | Topics | Hands-on Lab |
|---|--------|--------------|
| 1 | Declarative vs imperative, providers, resources, data sources, state | Provision a basic cloud resource |
| 2 | Blocks, arguments, expressions, types, variables, locals, outputs, functions | Build reusable configuration |
| 3 | Graph, `depends_on`, `lifecycle`, `count`, `for_each`, dynamic blocks | Provision repeated resources safely |
| 4 | Local/remote state, locking, drift, refresh, import, `state mv/rm`, sensitive data | Configure remote state and locking |
| 5 | Module inputs/outputs, versioning, composition, workspaces, directory strategies | Create a VPC module and dev/prod configs |
| 6 | `fmt`, `validate`, `plan`, `apply`, `destroy`, taint/replacement concepts, targeted operation cautions | Run a reviewed plan/apply workflow |
| 7 | Backend, state security, policy checks, PR plan, approvals, drift detection | Add Terraform plan to GitHub Actions |
| 8 | Provider aliases, provisioner cautions, `moved`/`import` blocks, testing, policy as code | Test a module and import an existing resource |
| 9 | Secrets, least privilege, tfsec/Checkov, OPA/Sentinel concepts, supply chain | Scan IaC in CI |

## Suggested Repository Layout

```text
terraform-learning/
├── README.md
├── 01-core-concepts/
├── 02-language-fundamentals/
├── 03-dependencies-and-repetition/
├── 04-state-management/
├── 05-modules-and-environments/
│   ├── modules/
│   │   └── vpc/
│   └── envs/
│       ├── dev/
│       └── prod/
├── 06-core-workflow/
├── 07-cicd-and-governance/
│   └── .github/workflows/
├── 08-advanced-and-testing/
└── 09-security/
```

A typical root module contains:

```text
main.tf          # resources and data sources
variables.tf     # input variable declarations
outputs.tf       # output values
providers.tf     # provider and required_providers config
versions.tf      # terraform version constraints
terraform.tfvars # variable values (never commit secrets)
```

---

## Module 1: Core Concepts

**Topics**

- **Declarative vs imperative:** you describe the desired end state and Terraform works out the steps to reach it, instead of scripting each action.
- **Providers:** plugins that talk to APIs (AWS, Azure, GCP, Kubernetes, GitHub, and more).
- **Resources:** infrastructure objects Terraform creates and manages.
- **Data sources:** read-only lookups of existing infrastructure or external data.
- **State:** Terraform's record mapping your configuration to real-world resources.

**Lab: Provision a basic cloud resource**

```hcl
terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

resource "aws_s3_bucket" "demo" {
  bucket = "my-unique-demo-bucket-12345"
}
```

```bash
terraform init
terraform plan
terraform apply
terraform destroy
```

**Checkpoint:** you can explain what `terraform.tfstate` contains and why it should not be edited by hand.

---

## Module 2: Language Fundamentals

**Topics**

- **Blocks and arguments:** the `block_type "label" { argument = value }` structure of HCL.
- **Types:** `string`, `number`, `bool`, `list`, `set`, `map`, `object`, `tuple`.
- **Variables:** inputs, with `type`, `default`, `description`, and `validation`.
- **Locals:** named expressions for reuse inside a module.
- **Outputs:** values exposed after apply or to calling modules.
- **Expressions and functions:** conditionals, `for` expressions, splat, string templates, and built-ins such as `merge`, `lookup`, `format`, `join`, `cidrsubnet`.

**Lab: Build reusable configuration**

```hcl
variable "environment" {
  type        = string
  description = "Deployment environment"
  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging, or prod."
  }
}

variable "tags" {
  type    = map(string)
  default = {}
}

locals {
  name_prefix = "app-${var.environment}"
  common_tags = merge(var.tags, { Environment = var.environment, ManagedBy = "terraform" })
}

output "name_prefix" {
  value = local.name_prefix
}
```

**Checkpoint:** the same configuration deploys to different environments by changing only variable values.

---

## Module 3: Dependencies and Repetition

**Topics**

- **Dependency graph:** Terraform builds a DAG from references between resources. Run `terraform graph` to inspect it.
- **`depends_on`:** an explicit dependency, for cases where none can be inferred from references.
- **`lifecycle`:** `create_before_destroy`, `prevent_destroy`, `ignore_changes`, `replace_triggered_by`, plus `precondition`/`postcondition`.
- **`count` vs `for_each`:** prefer `for_each` with stable keys; `count` is index-based, so removing a middle item shifts and recreates the later ones.
- **Dynamic blocks:** generate repeated nested blocks from a collection.

**Lab: Provision repeated resources safely**

```hcl
variable "buckets" {
  type = map(object({ versioning = bool }))
  default = {
    logs    = { versioning = false }
    backups = { versioning = true }
  }
}

resource "aws_s3_bucket" "this" {
  for_each = var.buckets
  bucket   = "demo-${each.key}-12345"

  lifecycle {
    prevent_destroy = false # set true for critical data
  }
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = { for k, v in var.buckets : k => v if v.versioning }
  bucket   = aws_s3_bucket.this[each.key].id
  versioning_configuration {
    status = "Enabled"
  }
}
```

**Checkpoint:** you can remove one map entry and confirm in the plan that only that resource is destroyed.

---

## Module 4: State Management

**Topics**

- **Local vs remote state:** remote backends (S3, GCS, Azure Blob, Terraform Cloud) enable teams to share state.
- **Locking:** prevents concurrent applies from corrupting state (for example DynamoDB, or S3 native locking in newer versions).
- **Drift and refresh:** detect changes made outside Terraform with `terraform plan -refresh-only`.
- **Import:** bring existing resources under management.
- **State surgery:** `terraform state list | show | mv | rm`. Back up state first.
- **Sensitive data:** state can contain secrets in plaintext. Encrypt it and restrict access.

**Lab: Configure remote state and locking**

```hcl
terraform {
  backend "s3" {
    bucket         = "my-terraform-state-bucket"
    key            = "envs/dev/terraform.tfstate"
    region         = "ap-south-1"
    dynamodb_table = "terraform-locks"
    encrypt        = true
  }
}
```

Steps:

1. Create the state bucket (versioning on, public access blocked, encryption on) and the lock table.
2. Add the backend block and run `terraform init -migrate-state`.
3. Open two terminals and run `apply` in both to observe the lock error.
4. Change a resource in the console, then run `terraform plan -refresh-only` to see drift.

**Checkpoint:** state is remote, encrypted, versioned, and locked.

---

## Module 5: Modules and Environments

**Topics**

- **Module inputs/outputs:** a module's public interface.
- **Versioning:** pin registry modules with `version = "~> 5.0"` or Git tags with `?ref=v1.2.0`.
- **Composition:** small focused modules combined in a root module, rather than deeply nested ones.
- **Workspaces:** multiple state instances per configuration. Useful, but not a substitute for separate environments with different access controls.
- **Directory strategies:** one directory per environment sharing modules (recommended for clarity and blast-radius control).

**Lab: Create a VPC module and dev/prod configs**

```text
modules/vpc/{main.tf,variables.tf,outputs.tf}
envs/dev/main.tf
envs/prod/main.tf
```

```hcl
# envs/dev/main.tf
module "vpc" {
  source   = "../../modules/vpc"
  name     = "dev"
  vpc_cidr = "10.10.0.0/16"
  az_count = 2
}
```

**Checkpoint:** dev and prod use the same module with different inputs and separate state.

---

## Module 6: Core Workflow

**Topics**

- `terraform fmt -recursive`: canonical formatting.
- `terraform validate`: syntax and internal consistency.
- `terraform plan -out=tfplan`: preview changes and save an exact plan.
- `terraform apply tfplan`: apply precisely what was reviewed.
- `terraform destroy`: tear down everything in the configuration.
- **Replacement:** use `terraform apply -replace=ADDRESS` (the modern replacement for `taint`).
- **Targeted operations:** `-target` is for exceptional recovery only. It skips dependency checks and can leave state inconsistent.

**Lab: Run a reviewed plan/apply workflow**

```bash
terraform fmt -check -recursive
terraform init
terraform validate
terraform plan -out=tfplan
terraform show tfplan          # review before approving
terraform apply tfplan
```

**Checkpoint:** you never run `apply` without a reviewed plan, and you can read a plan for `+`, `~`, `-`, and `-/+` (replace) actions.

---

## Module 7: CI/CD and Governance

**Topics**

- **Backend and state security:** least-privilege access to the state bucket and lock table.
- **Policy checks:** automated rules evaluated against the plan.
- **PR plan:** run `plan` on every pull request and post the result.
- **Approvals:** require human approval (protected environments) before `apply`.
- **Drift detection:** a scheduled `plan -refresh-only` or `plan -detailed-exitcode`.

**Lab: Add Terraform plan to GitHub Actions**

```yaml
# .github/workflows/terraform.yml
name: terraform
on:
  pull_request:
    paths: ["**.tf"]
permissions:
  id-token: write      # OIDC to the cloud, no long-lived keys
  contents: read
  pull-requests: write

jobs:
  plan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
      - name: Configure cloud credentials (OIDC)
        uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: ${{ vars.TF_PLAN_ROLE_ARN }}
          aws-region: ap-south-1
      - run: terraform fmt -check -recursive
      - run: terraform init -input=false
      - run: terraform validate
      - run: terraform plan -input=false -out=tfplan
```

Add a separate `apply` job that runs on merge to `main` and uses a protected GitHub Environment requiring approval.

**Checkpoint:** every PR shows a plan, and production applies need approval.

---

## Module 8: Advanced Topics and Testing

**Topics**

- **Provider aliases:** multiple configurations of one provider (multi-region or multi-account).
- **Provisioner cautions:** `local-exec` and `remote-exec` are a last resort. Prefer cloud-init, images, or configuration management.
- **`moved` blocks:** refactor resource addresses without destroying anything.
- **`import` blocks:** declarative, reviewable imports (with `terraform plan -generate-config-out=generated.tf`).
- **Testing:** native `terraform test` with `.tftest.hcl` files; Terratest for integration tests.
- **Policy as code:** OPA/Conftest or Sentinel against plan JSON.

**Lab: Test a module and import an existing resource**

```hcl
# tests/vpc.tftest.hcl
run "creates_expected_subnets" {
  command = plan

  variables {
    name     = "test"
    vpc_cidr = "10.0.0.0/16"
    az_count = 2
  }

  assert {
    condition     = length(aws_subnet.private) == 2
    error_message = "Expected 2 private subnets."
  }
}
```

```hcl
# import an existing bucket
import {
  to = aws_s3_bucket.legacy
  id = "my-existing-bucket"
}

# refactor without recreating
moved {
  from = aws_s3_bucket.old_name
  to   = aws_s3_bucket.new_name
}
```

```bash
terraform test
terraform plan -generate-config-out=generated.tf
```

**Checkpoint:** a no-op plan after import, and tests run on every PR.

---

## Module 9: Security

**Topics**

- **Secrets:** never hardcode them or commit `.tfvars` containing them. Use a secrets manager, environment variables, or ephemeral values, and mark variables `sensitive = true`.
- **Least privilege:** scoped IAM roles for plan (read-only) and apply, with OIDC instead of static keys.
- **Static analysis:** `tfsec` (now part of Trivy) and Checkov.
- **Policy concepts:** OPA (Rego) and Sentinel enforce organizational rules, such as no public buckets and required tags.
- **Supply chain:** pin provider and module versions, commit `.terraform.lock.hcl`, use trusted registries, and review module sources.

**Lab: Scan IaC in CI**

```yaml
  security:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Checkov
        uses: bridgecrewio/checkov-action@v12
        with:
          directory: .
          framework: terraform
      - name: Trivy config scan
        uses: aquasecurity/trivy-action@master
        with:
          scan-type: config
          scan-ref: .
          exit-code: 1
          severity: HIGH,CRITICAL
```

**Checkpoint:** CI fails on high-severity findings, and every finding is fixed or has a documented suppression.

---

## Command Cheat Sheet

| Command | Purpose |
|---------|---------|
| `terraform init` | Download providers/modules, configure backend |
| `terraform fmt -recursive` | Format code |
| `terraform validate` | Check configuration validity |
| `terraform plan -out=tfplan` | Preview and save a plan |
| `terraform apply tfplan` | Apply a saved plan |
| `terraform destroy` | Destroy all managed resources |
| `terraform output` | Show output values |
| `terraform state list` | List resources in state |
| `terraform state mv A B` | Rename or move a resource in state |
| `terraform state rm ADDR` | Stop managing a resource (does not delete it) |
| `terraform import ADDR ID` | Import an existing resource |
| `terraform apply -replace=ADDR` | Force recreation of a resource |
| `terraform plan -refresh-only` | Detect drift |
| `terraform test` | Run `.tftest.hcl` tests |
| `terraform graph` | Output the dependency graph (DOT) |

## Best Practices

- Keep state remote, encrypted, versioned, and locked.
- Always review a plan before applying, and apply the saved plan.
- Prefer `for_each` over `count` for collections.
- Pin Terraform, provider, and module versions; commit the lock file.
- Keep modules small, with clear inputs and outputs.
- Separate environments by directory and state, not only by workspace.
- Never commit secrets, state files, or `.terraform/`.
- Run `fmt`, `validate`, and security scans automatically in CI.

Suggested `.gitignore`:

```gitignore
.terraform/
*.tfstate
*.tfstate.*
*.tfplan
tfplan
crash.log
*.auto.tfvars
secrets.tfvars
```

## Further Reading

- [Terraform documentation](https://developer.hashicorp.com/terraform/docs)
- [Terraform Registry](https://registry.terraform.io/)
- [Terraform language reference](https://developer.hashicorp.com/terraform/language)
- [OpenTofu](https://opentofu.org/) (open-source fork)
- [Checkov](https://www.checkov.io/) and [Trivy](https://trivy.dev/)