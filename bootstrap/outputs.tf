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
