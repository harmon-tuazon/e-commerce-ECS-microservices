# Input variables for the root config.

variable "region" {
  description = "AWS region all resources are created in. Single-region deployment; change this one value to move regions."
  type        = string
  default     = "us-east-1"
}

variable "name_prefix" {
  description = "Short prefix used to name all resources in this project."
  type        = string
  default     = "soa"
}

variable "github_repo" {
  description = "GitHub repository allowed to assume the pipeline roles via OIDC, in GitHub's immutable-subject form: owner@ownerId/repo@repoId (see `gh api repos/<owner>/<repo>/actions/oidc/customization/sub`)."
  type        = string
  default     = "harmon-tuazon@127283161/e-commerce-ECS-microservices@1297540428"
}
