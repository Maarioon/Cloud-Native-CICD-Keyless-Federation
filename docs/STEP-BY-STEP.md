# Cloud-Native-CICD-Keyless-Federation: step-by-step guide

> Follow this document from top to bottom and you will have the whole project running on your own machine, understand every moving part, and know exactly what to change to build your own version. Commands are given for **Windows PowerShell** and for **macOS / Linux (bash)** wherever they differ.

## Contents

1. [What you are building](#what-you-are-building)
2. [Prerequisites](#prerequisites)
3. [Get the code](#get-the-code)
4. [Project map: what every file is for](#project-map-what-every-file-is-for)
5. [Set up your local environment](#set-up-your-local-environment)
6. [Build and understand it, step by step](#build-and-understand-it-step-by-step)
7. [Deploy the infrastructure](#deploy-the-infrastructure)
8. [Verify it works](#verify-it-works)
9. [How the CI pipeline protects you](#how-the-ci-pipeline-protects-you)
10. [Make it your own](#make-it-your-own)
11. [Troubleshooting](#troubleshooting)
12. [Clean up](#clean-up)
13. [Further reading](#further-reading)

## What you are building

Deployments from GitHub Actions to AWS with **no stored AWS credentials**. The workflow exchanges the run's OIDC token for short-lived STS credentials, and the role's trust policy only accepts tokens from this repository (and, for apply, only from `main`).

![Architecture](architecture.svg)

*Figure 1: the architecture you will assemble. The same diagram, with a written walkthrough of every box and arrow, is in [architecture.md](architecture.md).*

| | |
|---|---|
| Difficulty | Intermediate |
| Time to reproduce | 3 to 5 hours including cloud deployment |
| What you need | Git, Python 3.11+, Terraform 1.5+, AWS CLI v2 |
| Cloud cost | Deploying the Terraform creates billable AWS resources; see [Clean up](#clean-up). Running the tests costs nothing. |

**How much has been verified.** `terraform validate` passes for the Terraform in this repo, but it has **not** been applied to a real AWS account by the author, so read the plan carefully before you apply. Anything not listed here is a design described in the documentation rather than something measured.

## Prerequisites

Install each tool below, then run its check command. Every check should print a version number rather than an error.

| Tool | Windows (PowerShell) | macOS (Homebrew) | Check |
|---|---|---|---|
| Git | `winget install --id Git.Git -e` | `brew install git` | `git --version` |
| Python 3.12+ | `winget install --id Python.Python.3.12 -e` | `brew install python@3.12` | `python --version` |
| Terraform 1.10.0+ | `winget install --id Hashicorp.Terraform -e` | `brew install hashicorp/tap/terraform` | `terraform version` |
| AWS CLI v2 | `winget install --id Amazon.AWSCLI -e` | `brew install awscli` | `aws --version` |

On Linux use your package manager (`apt`, `dnf`, ...) or the vendor's download page for the same tools.

**An AWS account** is also required for the deployment steps. Create one at <https://aws.amazon.com>, then create an IAM user or SSO profile for yourself (do not use the root user for daily work), and configure it:

```bash
aws configure sso        # recommended: short-lived credentials
# or: aws configure         # access key + secret for an IAM user
aws sts get-caller-identity   # prints the account you are about to change
```
Always run that last command before `terraform apply`. It prints the account ID and ARN that Terraform will act on. **Never paste that account ID into a public repository, issue or screenshot.**

## Get the code

```bash
git clone https://github.com/Maarioon/Cloud-Native-CICD-Keyless-Federation.git
cd Cloud-Native-CICD-Keyless-Federation
```
Look around before you run anything:

```bash
ls            # macOS / Linux
dir           # Windows
```
## Project map: what every file is for

| Path | What it is |
|---|---|
| `.editorconfig` | Editor formatting rules |
| `.github/workflows/terraform.yml` | YAML configuration |
| `.gitignore` | Files Git must never track (virtualenvs, state, secrets) |
| `LICENSE` | MIT license |
| `README.md` | Project overview |
| `bootstrap/.terraform.lock.hcl` | Pinned provider checksums (commit this file) |
| `bootstrap/main.tf` | Terraform configuration (11 resources) |
| `bootstrap/outputs.tf` | Terraform configuration (4 outputs) |
| `bootstrap/variables.tf` | Terraform configuration (6 variables) |
| `bootstrap/versions.tf` | Terraform and provider version pins |
| `docs/architecture.md` | Documentation |
| `docs/architecture.svg` | Architecture diagram (vector) |
| `infra/.terraform.lock.hcl` | Pinned provider checksums (commit this file) |
| `infra/main.tf` | Terraform configuration (4 resources, 2 variables, 1 outputs) |
| `infra/versions.tf` | Terraform and provider version pins |
| `scripts/no_static_keys.sh` | Shell script: Fail if the repo contains anything shaped like a long-lived AWS access key. |

## Set up your local environment

**Step 1. Create an isolated Python environment** so this project's packages do not mix with anything else on your machine.

Windows PowerShell:

```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
```
If PowerShell refuses to run the script, run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once and retry.

macOS / Linux:

```bash
python3 -m venv .venv
source .venv/bin/activate
```
Your prompt now starts with `(.venv)`. Everything you install from here stays inside this folder.

**Step 2. Install the dependencies.**

```bash
pip install pytest
```
**Step 3. Run the tests.** This is the quickest way to prove your environment is correct.

```bash
python -m pytest -v
```
Read the first failure message in the output; it tells you which dependency or setting is missing.

## Build and understand it, step by step

This is the heart of the guide. Each step explains **what** you are building, **why** it is designed that way, and shows the real code from this repository so you can copy the approach for your own project.

### Commands and notes from the project documentation

These sections come from the project's own README and cover the project-specific commands in the order the author uses them.

**Setup**

1. **Bootstrap** (once per account, using an admin session such as SSO - not an access key):

   ```bash
   cd bootstrap
   terraform init
   terraform apply \
     -var github_org=YOUR_ORG \
     -var github_repo=YOUR_REPO \
     -var state_bucket_name=YOUR-UNIQUE-STATE-BUCKET
   ```

   Outputs the two role ARNs and the state bucket name.

2. **Repository variables** (Settings -> Secrets and variables -> Actions -> *Variables*; these are not secrets):

   | Variable | Value |
   |---|---|
   | `AWS_REGION` | e.g. `us-east-1` |
   | `AWS_PLAN_ROLE_ARN` | `plan_role_arn` output |
   | `AWS_APPLY_ROLE_ARN` | `apply_role_arn` output |
   | `TF_STATE_BUCKET` | `state_bucket` output |

3. **Branch protection** on `main`: require the `plan` check and a review. Because the apply role trusts only `refs/heads/main`, a branch or a fork PR cannot obtain it.

## Deploy the infrastructure

> **Read this first.** The commands below create real AWS resources in your account, and some of them cost money while they exist. `terraform plan` is free and changes nothing, so always run it and read it before `apply`. When you finish experimenting run `terraform destroy` (see [Clean up](#clean-up)).

### Terraform root: `bootstrap`

Files: `main.tf`, `outputs.tf`, `variables.tf`, `versions.tf`. Providers: aws.

**Variables you can set**

| Variable | Type | Default | Meaning |
|---|---|---|---|
| `region` | `string` | `"us-east-1"` | see the file |
| `github_org` | `string` | `(required)` | GitHub organisation or user that owns the repository. |
| `github_repo` | `string` | `(required)` | Repository name (without the org). |
| `state_bucket_name` | `string` | `(required)` | Globally unique name for the Terraform state bucket. |
| `apply_branch` | `string` | `"main"` | Only this branch may assume the apply role. |
| `resource_prefix` | `string` | `"keyless-demo"` | Prefix of the resources the apply role is allowed to manage. |

**Resources it creates and why each exists**

| Resource | Name | Purpose |
|---|---|---|
| `aws_iam_openid_connect_provider` | `github` | OIDC identity provider trusted by IAM |
| `aws_s3_bucket` | `state` | S3 bucket |
| `aws_s3_bucket_versioning` | `state` | Turns on object versioning for a bucket |
| `aws_s3_bucket_server_side_encryption_configuration` | `state` | Default encryption for a bucket |
| `aws_s3_bucket_public_access_block` | `state` | Blocks all public access to a bucket |
| `aws_iam_role` | `plan` | IAM role that a service or user assumes |
| `aws_iam_role_policy_attachment` | `plan_readonly` | Attaches a managed policy to a role |
| `aws_iam_role_policy` | `plan_state` | Inline permissions attached to a role |
| `aws_iam_role` | `apply` | IAM role that a service or user assumes |
| `aws_iam_role_policy` | `apply_state` | Inline permissions attached to a role |
| `aws_iam_role_policy` | `apply_infra` | Inline permissions attached to a role |

**Outputs printed after apply:** `plan_role_arn`, `apply_role_arn`, `state_bucket`, `account_id`

**Step 1. Move into the folder and download the providers**

```bash
cd bootstrap
terraform init
```
`init` downloads the provider plugins and prepares the working directory. It is safe to run repeatedly.

**Step 2. Format and validate** (catches typos and wrong argument names without touching AWS)

```bash
terraform fmt -check
terraform validate
```
You should see `Success! The configuration is valid.`

**Step 3. (Optional) override variables.** Create `terraform.tfvars` next to the `.tf` files. It is git-ignored, so values stay private:

```hcl
region = "us-east-1"
github_org = "CHANGE_ME"
github_repo = "CHANGE_ME"
state_bucket_name = "CHANGE_ME"
apply_branch = "main"
resource_prefix = "keyless-demo"
```
**Step 4. Preview the changes**

```bash
terraform plan -out tfplan
```
Read the list. `+` means create, `~` update in place, `-` destroy. On a first run you should see only `+` lines. If you see anything you do not understand, stop and ask before continuing.

**Step 5. Apply exactly the plan you reviewed**

```bash
terraform apply tfplan
```
**Step 6. Confirm the result**

```bash
terraform output
terraform state list
```
<details>
<summary><code>bootstrap/main.tf</code> (168 lines) &mdash; click to read the full file</summary>

```hcl
data "aws_caller_identity" "current" {}

locals {
  repo_slug = "${var.github_org}/${var.github_repo}"
  oidc_host = "token.actions.githubusercontent.com"
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

# ---------------------------------------------------------------- state bucket
resource "aws_s3_bucket" "state" {
  bucket = var.state_bucket_name
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ---------------------------------------------------------------- trust policies
data "aws_iam_policy_document" "trust_plan" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["repo:${local.repo_slug}:pull_request"]
    }
  }
}

data "aws_iam_policy_document" "trust_apply" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["repo:${local.repo_slug}:ref:refs/heads/${var.apply_branch}"]
    }
  }
}

# ---------------------------------------------------------------- permissions
data "aws_iam_policy_document" "state_read" {
  statement {
    sid       = "ListState"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }

  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
}

data "aws_iam_policy_document" "state_write" {
  statement {
    sid       = "ListState"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }

  statement {
    sid       = "ReadWriteState"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
}

data "aws_iam_policy_document" "apply_infra" {
  statement {
    sid       = "ManageDemoBuckets"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::${var.resource_prefix}-*", "arn:aws:s3:::${var.resource_prefix}-*/*"]
  }

  statement {
    sid       = "ListBucketsForPlan"
    actions   = ["s3:ListAllMyBuckets", "s3:GetBucketLocation"]
    resources = ["*"]
  }
}

# ---------------------------------------------------------------- roles
resource "aws_iam_role" "plan" {
  name                 = "gha-terraform-plan"
  assume_role_policy   = data.aws_iam_policy_document.trust_plan.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "plan_state" {
  name   = "state-read"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.state_read.json
}

resource "aws_iam_role" "apply" {
  name                 = "gha-terraform-apply"
  assume_role_policy   = data.aws_iam_policy_document.trust_apply.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "apply_state" {
  name   = "state-write"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.state_write.json
}

resource "aws_iam_role_policy" "apply_infra" {
  name   = "managed-infrastructure"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.apply_infra.json
}
```

</details>

<details>
<summary><code>bootstrap/outputs.tf</code> (15 lines) &mdash; click to read the full file</summary>

```hcl
output "plan_role_arn" {
  value = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  value = aws_iam_role.apply.arn
}

output "state_bucket" {
  value = aws_s3_bucket.state.bucket
}

output "account_id" {
  value = data.aws_caller_identity.current.account_id
}
```

</details>

<details>
<summary><code>bootstrap/variables.tf</code> (31 lines) &mdash; click to read the full file</summary>

```hcl
variable "region" {
  type    = string
  default = "us-east-1"
}

variable "github_org" {
  type        = string
  description = "GitHub organisation or user that owns the repository."
}

variable "github_repo" {
  type        = string
  description = "Repository name (without the org)."
}

variable "state_bucket_name" {
  type        = string
  description = "Globally unique name for the Terraform state bucket."
}

variable "apply_branch" {
  type        = string
  default     = "main"
  description = "Only this branch may assume the apply role."
}

variable "resource_prefix" {
  type        = string
  default     = "keyless-demo"
  description = "Prefix of the resources the apply role is allowed to manage."
}
```

</details>

<details>
<summary><code>bootstrap/versions.tf</code> (21 lines) &mdash; click to read the full file</summary>

```hcl
terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.81"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      ManagedBy = "terraform"
      Stack     = "github-oidc-bootstrap"
    }
  }
}
```

</details>

### Terraform root: `infra`

Files: `main.tf`, `versions.tf`. Providers: aws.

**Variables you can set**

| Variable | Type | Default | Meaning |
|---|---|---|---|
| `region` | `string` | `"us-east-1"` | see the file |
| `resource_prefix` | `string` | `"keyless-demo"` | see the file |

**Resources it creates and why each exists**

| Resource | Name | Purpose |
|---|---|---|
| `aws_s3_bucket` | `artifacts` | S3 bucket |
| `aws_s3_bucket_versioning` | `artifacts` | Turns on object versioning for a bucket |
| `aws_s3_bucket_server_side_encryption_configuration` | `artifacts` | Default encryption for a bucket |
| `aws_s3_bucket_public_access_block` | `artifacts` | Blocks all public access to a bucket |

**Outputs printed after apply:** `artifacts_bucket`

**Step 1. Move into the folder and download the providers**

```bash
cd infra
terraform init
```
`init` downloads the provider plugins and prepares the working directory. It is safe to run repeatedly.

**Step 2. Format and validate** (catches typos and wrong argument names without touching AWS)

```bash
terraform fmt -check
terraform validate
```
You should see `Success! The configuration is valid.`

**Step 3. (Optional) override variables.** Create `terraform.tfvars` next to the `.tf` files. It is git-ignored, so values stay private:

```hcl
region = "us-east-1"
resource_prefix = "keyless-demo"
```
**Step 4. Preview the changes**

```bash
terraform plan -out tfplan
```
Read the list. `+` means create, `~` update in place, `-` destroy. On a first run you should see only `+` lines. If you see anything you do not understand, stop and ask before continuing.

**Step 5. Apply exactly the plan you reviewed**

```bash
terraform apply tfplan
```
**Step 6. Confirm the result**

```bash
terraform output
terraform state list
```
<details>
<summary><code>infra/main.tf</code> (45 lines) &mdash; click to read the full file</summary>

```hcl
variable "region" {
  type    = string
  default = "us-east-1"
}

variable "resource_prefix" {
  type    = string
  default = "keyless-demo"
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "artifacts" {
  bucket = "${var.resource_prefix}-artifacts-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_versioning" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

output "artifacts_bucket" {
  value = aws_s3_bucket.artifacts.bucket
}
```

</details>

<details>
<summary><code>infra/versions.tf</code> (28 lines) &mdash; click to read the full file</summary>

```hcl
terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.81"
    }
  }

  backend "s3" {
    key          = "infra/terraform.tfstate"
    use_lockfile = true
    encrypt      = true
    # bucket and region are supplied at init time: -backend-config="bucket=..." (see workflow)
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      ManagedBy = "terraform"
      Stack     = "infra"
    }
  }
}
```

</details>

## Verify it works

This repository is mostly configuration, so verification is done with the tool's own checks: run the commands in the earlier steps and confirm each reports success.

**Further checks suggested by the project:**

In the workflow log, the *Configure AWS credentials* step prints the assumed role. To prove the trust policy rejects other callers, run the workflow from a feature branch with the apply role ARN; the step fails with `Not authorized to perform sts:AssumeRoleWithWebIdentity`.

## How the CI pipeline protects you

This repository has no CI workflow. To add one, create `.github/workflows/ci.yml` that installs the dependencies and runs the test command above.

## Make it your own

Follow this checklist to turn the project into your own, not a copy of mine:

1. **Fork or copy.** Click *Fork* on GitHub (or `git clone` then delete `.git` and run `git init`) so history starts clean.
2. **Rename identifiers.** Search for the project's resource and package names and replace them with yours: `git grep -n "<old-name>"`.
3. **Set your own values.** Put your region, domain names and sizing in `terraform.tfvars`; nothing account-specific is committed. Never commit state files or credentials.
4. **Change one resource at a time.** Edit a `.tf` file, run `terraform plan`, read the diff, apply, and commit. Small steps are easy to roll back.
5. **Keep the tests green.** They are your safety net when you change thresholds, schemas or rules.
6. **Update the diagram** in `docs/architecture.svg` and the notes in `docs/architecture.md` whenever the design changes, so the documentation stays true.
7. **Never commit secrets or account IDs.** Use environment variables or a secret manager; `.gitignore` already excludes common secret files.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `python` is not recognized | Python not on PATH | Reinstall and tick *Add python.exe to PATH*; or use `py` on Windows |
| `ModuleNotFoundError` when running tests | Virtual environment not active or dependencies not installed | Activate `.venv`, then re-run the install command |
| PowerShell: *running scripts is disabled* | Execution policy | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` |
| `pytest` collects 0 tests | Wrong directory | Run it from the repository root, where `conftest.py` lives |
| `Error: No valid credential sources found` | AWS credentials missing or expired | `aws sso login` or `aws configure`, then `aws sts get-caller-identity` |
| `AccessDenied` during apply | The IAM identity lacks permission | Attach the permissions the failing service needs; the message names the action |
| `BucketAlreadyExists` / name taken | S3 and some other names are global | Add a unique suffix variable to the name |
| `Error acquiring the state lock` | A previous run was interrupted | Confirm nobody else is running, then `terraform force-unlock <ID>` |
| Plan wants to destroy something unexpectedly | Resource renamed or moved | Use `terraform state mv` or a `moved` block instead of recreating |
| Provider download fails (`PROTOCOL_ERROR`, timeout) | Flaky network | Re-run `terraform init`; set `TF_PLUGIN_CACHE_DIR` to cache providers |

## Clean up

Destroy cloud resources as soon as you finish so they stop costing money:

```bash
terraform destroy
```
Review the list, type `yes`, and wait. Afterwards check the AWS console (or `terraform state list`, which should be empty). Some resources such as KMS keys are scheduled for deletion after a waiting period; that is normal.

Leave the Python environment with `deactivate` and delete the `.venv` folder when you no longer need it.

## Further reading

- [Terraform AWS provider docs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs)
- [pytest documentation](https://docs.pytest.org/)
- [AWS documentation](https://docs.aws.amazon.com/)

- Architecture write-up for this repo: [architecture.md](architecture.md)

