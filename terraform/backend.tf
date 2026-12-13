# backend.tf: State liegt lokal in terraform/terraform.tfstate (per .gitignore ausgeschlossen)
terraform {
  backend "local" {
    path = "terraform.tfstate"
  }
}
