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
