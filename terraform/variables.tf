# variables.tf: alle Eingabewerte, Secrets ohne Default nur via TF_VAR_*-Env (nie im Repo)

variable "domain" {
  type        = string
  default     = "metzler.systems"
  description = "Apex-Domain der Website"
}

variable "netcup_server_id" {
  type        = number
  description = "SCP-Server-ID des gemieteten netcup-Servers"
}

variable "netcup_user_id" {
  type        = number
  description = "SCP-Benutzer-ID des netcup-Accounts (SCP: Stammdaten)"
}

variable "netcup_scp_refresh_token" {
  type        = string
  sensitive   = true
  description = "Offline Refresh Token aus SCP"
}

variable "hcloud_token" {
  type        = string
  sensitive   = true
  description = "Hetzner-Cloud-API-Token"
}

variable "ssh_public_key" {
  type        = string
  description = "Oeffentlicher SSH-Key fuer den SCP-Login"
}

variable "ssh_key_name" {
  type        = string
  default     = "metzler-systems"
  description = "Name des SSH-Keys im netcup SCP"
}

variable "ssh_allowed_sources" {
  type        = list(string)
  sensitive   = true
  default     = []
  description = "CIDR fuer zugriff"

  validation {
    condition     = alltrue([for s in var.ssh_allowed_sources : can(cidrhost(s, 0))])
    error_message = "ssh_allowed_sources muss eine Liste gueltiger CIDRs sein (z.B. [\"<home-ip>/32\"])"
  }
}

variable "server_ipv6" {
  type        = string
  sensitive   = true
  default     = ""
  description = "Optionale globale IPv6 des Servers fuer AAAA-Records"

  validation {
    condition     = var.server_ipv6 == "" || can(cidrhost("${var.server_ipv6}/128", 0))
    error_message = "server_ipv6 muss leer oder eine gueltige IPv6-Adresse sein"
  }
}
