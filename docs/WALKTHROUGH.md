# Hands-on walkthrough: deploy to AWS from GitHub Actions with no stored keys

You will set up the pattern most mature teams use for CI to cloud access: GitHub proves *who it is* with a short-lived OIDC token, AWS exchanges it for temporary credentials, and **no access key is stored anywhere**. You will build the trust, wire the workflow, then deliberately break it to see the guard rails work.

Time: about 90 minutes. You need an AWS **lab** account with admin access through SSO (not a long-lived key), Terraform 1.5+, the AWS CLI, Git, and a GitHub repository you own (fork this one).

---

## Step 0. Why keyless? (3 minutes)

Stored keys (`AWS_ACCESS_KEY_ID` in GitHub secrets) leak through logs, forks and laptops, never expire, and nobody notices when copied. With OIDC:

1. The workflow asks GitHub for a signed JWT. Its claims say which repository, branch or event produced it (`sub`) and who it is meant for (`aud`).
2. The job calls `sts:AssumeRoleWithWebIdentity` with that token.
3. AWS verifies the signature against the GitHub OIDC provider **you registered**, then checks the role's **trust policy** conditions against the claims.
4. If they match, AWS returns credentials valid for at most an hour.

The security lives in the trust policy conditions. A role that trusts "any token from GitHub" would let *every repository on GitHub* assume it. This project pins the exact repository and branch.

---

## Step 1. Fork and clone

```powershell
git clone https://github.com/<you>/Cloud-Native-CICD-Keyless-Federation.git
cd Cloud-Native-CICD-Keyless-Federation
aws sso login            # or your usual admin login; confirm with:
aws sts get-caller-identity
```

Run the identity check every time you switch accounts. Never paste its output (it contains your account ID) into public places.

---

## Step 2. Understand the bootstrap stack (run once by a human admin)

Open `bootstrap/main.tf`. It creates the things the pipeline needs but cannot create for itself:

| Resource | Purpose |
|---|---|
| `aws_iam_openid_connect_provider.github` | Tells AWS to trust tokens issued by `token.actions.githubusercontent.com`, with `client_id_list = ["sts.amazonaws.com"]` |
| `aws_s3_bucket.state` plus versioning, KMS encryption, public-access block | Remote Terraform state with history, encryption and no public exposure |
| `trust_plan` document | Role for **pull requests**: `sub` must equal `repo:ORG/REPO:pull_request` |
| `trust_apply` document | Role for **main**: `sub` must equal `repo:ORG/REPO:ref:refs/heads/main` (branch comes from `var.apply_branch`) |
| `state_read` / `state_write` / `apply_infra` documents | Permissions: the plan role can only read state (plus read-only access); the apply role can write state and manage only resources starting with `var.resource_prefix` |

Read the two trust documents side by side. Both have the same `aud` condition, but different `sub` values. That single difference is the whole separation of duties: a pull request (including one from a fork) can only get the read-only plan role; only code that has been **merged to main** can get the apply role.

---

## Step 3. Run the bootstrap

```powershell
cd bootstrap
terraform init
terraform apply `
  -var github_org=<your-github-user-or-org> `
  -var github_repo=Cloud-Native-CICD-Keyless-Federation `
  -var state_bucket_name=<globally-unique-bucket-name>
```

Terraform lists what it will create; read it, then type `yes`. The outputs are `plan_role_arn`, `apply_role_arn`, `state_bucket` and `account_id`. Copy the first three; you need them next. The bucket name must be globally unique across all of AWS, so add a suffix such as your initials and a number.

Bootstrap state is local here on purpose (it creates the bucket the other stack uses). Keep that state file safe and **never commit it**.

---

## Step 4. Give GitHub the non-secret settings

In your repository: **Settings > Secrets and variables > Actions > Variables** (Variables, not Secrets, because role ARNs are not secret):

| Variable | Value |
|---|---|
| `AWS_REGION` | for example `us-east-1` |
| `AWS_PLAN_ROLE_ARN` | `plan_role_arn` output |
| `AWS_APPLY_ROLE_ARN` | `apply_role_arn` output |
| `TF_STATE_BUCKET` | `state_bucket` output |

Then protect `main`: **Settings > Branches > Add rule**, require the `plan` status check and one review. Branch protection plus the `sub` condition together mean nobody can reach the apply role without review.

---

## Step 5. Read the workflow

`.github/workflows/terraform.yml`:

- `permissions: id-token: write` is what allows the job to request the OIDC token. Without it, role assumption fails. `contents: read` and `pull-requests: write` let it read code and post the plan comment. There are no `AWS_*` secrets anywhere.
- `concurrency` serialises runs per ref so two applies never race.
- Job `hygiene`: runs `scripts/no_static_keys.sh` (fails if anything shaped like `AKIA...`/`ASIA...` or the words `AWS_SECRET_ACCESS_KEY` appear in the repo or workflows), then `terraform fmt -check` and `validate` for the bootstrap stack.
- Job `plan` (only on pull requests, after `hygiene`): `aws-actions/configure-aws-credentials` assumes `AWS_PLAN_ROLE_ARN`, `terraform init` points at the state bucket, `terraform plan -lock=false` runs, and a script posts the last 60,000 characters as a PR comment so reviewers see exactly what will change.
- Job `apply` (only on push to `main`): assumes `AWS_APPLY_ROLE_ARN` with a 3,600 second session, prints `aws sts get-caller-identity` as proof of which identity ran, then `terraform apply -auto-approve`.

---

## Step 6. Make a change through the pipeline

```powershell
cd ..
git checkout -b add-tag
# edit infra/main.tf: add a tag to the example artifact bucket
git commit -am "Tag the artifact bucket"
git push -u origin add-tag
```

Open a pull request. Watch **Actions**: `hygiene` then `plan` should pass and a comment appears with the plan. Merge it. The `apply` job runs on `main`; open the log and look at the *Configure AWS credentials* step and the `get-caller-identity` output: the assumed role is `gha-terraform-apply` with a session name containing the run ID. No key was involved.

---

## Step 7. Prove the guard rails (the best part)

Security you have not tried to break is a guess. Try these three:

1. **Wrong branch.** On a feature branch, temporarily change the plan job's role ARN to the apply role ARN and push. The job fails at *Configure AWS credentials* with `Not authorized to perform sts:AssumeRoleWithWebIdentity`, because `sub` is `...:pull_request`, not `...:ref:refs/heads/main`. Revert.
2. **Static key tripwire.** Add a line containing the text `AWS_SECRET_ACCESS_KEY` to a workflow and push. `hygiene` fails with `workflows must not reference static AWS secrets`. Revert.
3. **Wrong audience or repo.** In the trust policy, change `repo:ORG/REPO` to a different repository name, apply bootstrap, and rerun; assumption fails. This is what protects you from other people's repositories.

---

## Step 8. Harden it further (optional)

- Change the apply `sub` to `repo:ORG/REPO:environment:production`, create a GitHub **Environment** called `production` with required reviewers, and set `environment: production` on the apply job. Now a human approval gates every apply.
- Add a `repository_owner` condition if your organisation allows it.
- Replace the apply role's permissions with exactly what your own stack needs; the `resource_prefix` variable shows the pattern (only resources whose names start with the prefix).

## Step 9. Clean up

```powershell
cd infra ; terraform init -backend-config="bucket=<state-bucket>" ; terraform destroy
cd ..\bootstrap ; terraform destroy
```

The state bucket is versioned, so empty all versions before destroying it, or Terraform will refuse. Then delete the repository variables.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Credentials could not be loaded` | Missing `id-token: write` | Add the permission to the workflow or job |
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | `sub` or `aud` mismatch | Compare the token `sub` (log it from a throwaway job) with the trust policy; check org and repo spelling and case |
| PR from a fork cannot plan | Forks get no OIDC token by default | Expected and safe; plan on a branch in the main repository |
| `BucketAlreadyExists` | State bucket name not unique | Choose another name |
| `AccessDenied` on apply | Resource name outside the prefix | Name resources with the prefix or widen the apply policy deliberately |
