# backend.tf: Remote State in HCP Terraform
terraform {
  cloud {
    organization = "miathedev"

    workspaces {
      name = "metzler-systems"
    }
  }
}
