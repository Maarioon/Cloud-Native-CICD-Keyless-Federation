# Architecture

![Architecture](architecture.svg)

## Token exchange

1. The job has `permissions: id-token: write`, so the runner can request an OIDC JWT from `token.actions.githubusercontent.com`.
2. `aws-actions/configure-aws-credentials` calls STS `AssumeRoleWithWebIdentity` with that JWT and the role ARN.
3. STS validates the signature against the IAM OIDC provider, then evaluates the role's trust policy against the token's claims (`aud`, `sub`).
4. If the conditions match, STS returns credentials valid for the role's session duration (1 hour max here).

## Claims used

| Claim | Example | Used for |
|---|---|---|
| `aud` | `sts.amazonaws.com` | Reject tokens minted for another audience |
| `sub` (PR) | `repo:acme/platform:pull_request` | Plan role |
| `sub` (push) | `repo:acme/platform:ref:refs/heads/main` | Apply role |
| `job_workflow_ref` | `acme/platform/.github/workflows/terraform.yml@refs/heads/main` | Optional pin to a specific workflow file |

## Why two roles

Pull requests from the same repository can read the plan role, so a malicious or mistaken PR can never obtain write access. The apply role is unreachable except from the protected default branch.

## State

Remote state lives in a versioned, encrypted S3 bucket created by bootstrap. Locking uses S3 native lock files (`use_lockfile`, Terraform 1.10+), so no DynamoDB table is needed.
