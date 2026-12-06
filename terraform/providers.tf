# providers.tf: Terraform-Version und Provider-Pins (rixlhq/netcup SCP-API, hetznercloud/hcloud inkl. DNS)

terraform {
  # >= 1.10 wegen HCP-cloud-Backend, provider functions und import-Bloecken
  required_version = ">= 1.10"

  required_providers {
    netcup = {
      source  = "rixlhq/netcup"
      version = "~> 2.1"
    }
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.71"
    }
  }
}

# Secrets nur als TF_VAR_*-Umgebungsvariablen (lokal export, CI GitHub Secrets), nie aus Repo-Dateien
provider "netcup" {
  scp_refresh_token = var.netcup_scp_refresh_token
}

provider "hcloud" {
  token = var.hcloud_token
}
