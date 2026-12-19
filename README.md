# Cloud-Native-CICD-Keyless-Federation

> **New here? Start with the [step-by-step guide](docs/STEP-BY-STEP.md)** and the **[hands-on walkthrough](docs/WALKTHROUGH.md).** The guide walks through prerequisites, setup, building each component, deploying, verifying, troubleshooting and adapting the project to your own.

Deployments from GitHub Actions to AWS with **no stored AWS credentials**. The workflow exchanges the run's OIDC token for short-lived STS credentials, and the role's trust policy only accepts tokens from this repository (and, for apply, only from `main`).

![Architecture](docs/architecture.svg)

## Why

Long-lived access keys in CI secrets are the most common way cloud accounts are compromised: they leak through logs and forks, they are rarely rotated, and nobody notices when they are copied. OIDC federation replaces them with credentials that last under an hour and are bound to a specific repo, branch and workflow run.

## Layout

```
bootstrap/   one-time stack (run by an admin): OIDC provider, plan/apply roles, state bucket
infra/       the stack the pipeline deploys (example: artifact bucket)
.github/     workflow: plan on PR, apply on main
docs/        architecture and trust-policy notes
scripts/     helper checks used in CI
```

## Setup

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

## What the trust policies enforce

| Role | `aud` | `sub` | Permissions |
|---|---|---|---|
| `gha-terraform-plan` | `sts.amazonaws.com` | `repo:ORG/REPO:pull_request` | ReadOnly + read state |
| `gha-terraform-apply` | `sts.amazonaws.com` | `repo:ORG/REPO:ref:refs/heads/main` | Scoped to the resources in `infra/` + read/write state |

Session duration is capped at 1 hour. Nothing in the workflow uses `AWS_ACCESS_KEY_ID` or `AWS_SECRET_ACCESS_KEY`; CI fails if it finds an access-key-shaped string in the repo.

## Verifying it works

In the workflow log, the *Configure AWS credentials* step prints the assumed role. To prove the trust policy rejects other callers, run the workflow from a feature branch with the apply role ARN; the step fails with `Not authorized to perform sts:AssumeRoleWithWebIdentity`.

## Hardening options

- Switch the apply role's `sub` to `repo:ORG/REPO:environment:production` and use a protected GitHub Environment with required reviewers.
- Pin the workflow with the `job_workflow_ref` claim so only `.github/workflows/terraform.yml@refs/heads/main` can assume the role.
- Add a permissions boundary to the apply role (see `Enterprise-RBAC-Least-Privilege-Architecture`).
