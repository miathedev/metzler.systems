# main.tf

locals {
  fqdn = "k3s.${var.domain}"

  # Primaeres Interface und IPv4 kommen aus der SCP-API statt aus der Config:
  ipv4_interfaces   = [for i in data.netcup_scp_server_interfaces.this.scp_server_interfaces : i if length(i.ipv4addresses) > 0]
  primary_interface = sensitive(one(local.ipv4_interfaces))
  server_ipv4       = sensitive(local.primary_interface.ipv4addresses[0].ip)
}

check "primary_interface" {
  assert {
    condition     = length(local.ipv4_interfaces) == 1
    error_message = "Erwartet genau ein Interface mit IPv4 auf dem netcup-Server"
  }
}

data "netcup_scp_server_interfaces" "this" {
  server_id = var.netcup_server_id
}

data "hcloud_zone" "this" {
  name = var.domain
}

resource "hcloud_zone_rrset" "apex_a" {
  zone = data.hcloud_zone.this.name
  name = "@"
  type = "A"
  ttl  = 300
  records = [
    { value = local.server_ipv4 },
  ]
}

resource "hcloud_zone_rrset" "www_a" {
  zone = data.hcloud_zone.this.name
  name = "www"
  type = "A"
  ttl  = 300
  records = [
    { value = local.server_ipv4 },
  ]
}

# Optionale AAAA-Records, sobald der Server eine globale IPv6 bekommt
resource "hcloud_zone_rrset" "apex_aaaa" {
  count = var.server_ipv6 == "" ? 0 : 1

  zone = data.hcloud_zone.this.name
  name = "@"
  type = "AAAA"
  ttl  = 300
  records = [
    { value = var.server_ipv6 },
  ]
}

resource "hcloud_zone_rrset" "www_aaaa" {
  count = var.server_ipv6 == "" ? 0 : 1

  zone = data.hcloud_zone.this.name
  name = "www"
  type = "AAAA"
  ttl  = 300
  records = [
    { value = var.server_ipv6 },
  ]
}

# CAA schraenkt ein, welche CA Zertifikate fuer die Domain ausstellen darf
resource "hcloud_zone_rrset" "caa" {
  zone = data.hcloud_zone.this.name
  name = "@"
  type = "CAA"
  ttl  = 300
  records = [
    { value = "0 issue \"letsencrypt.org\"" },
  ]
}

resource "netcup_scp_server" "this" {
  server_id = var.netcup_server_id
  hostname  = local.fqdn
  nickname  = "metzler-systems k3s"
  autostart = true
}

# rDNS fuer die IPv4, damit Mails vom Server nicht als Spam gewertet werden
resource "netcup_scp_rdns" "ipv4" {
  ip         = local.server_ipv4
  ip_version = provider::netcup::ip_version(local.server_ipv4)
  rdns       = local.fqdn
}

# rDNS mitpublishen, sobald der Server eine globale IPv6 hat
resource "netcup_scp_rdns" "ipv6" {
  count = var.server_ipv6 == "" ? 0 : 1

  ip         = var.server_ipv6
  ip_version = provider::netcup::ip_version(var.server_ipv6)
  rdns       = local.fqdn
}

resource "netcup_scp_user_firewall_policy" "web" {
  user_id     = var.netcup_user_id
  name        = "metzler-systems-web"
  description = "HTTP/HTTPS oeffentlich, SSH nur von erlaubten Quellen"

  rules = concat(
    [
      {
        action            = "ACCEPT"
        direction         = "INGRESS"
        protocol          = "TCP"
        destination_ports = "80"
        sources           = ["0.0.0.0/0"]
      },
      {
        action            = "ACCEPT"
        direction         = "INGRESS"
        protocol          = "TCP"
        destination_ports = "443"
        sources           = ["0.0.0.0/0"]
      },
      # ICMPv4 (u.a. Fragmentation-Needed) fuer PMTUD — ohne gaeme es ein Blackhole
      {
        action    = "ACCEPT"
        direction = "INGRESS"
        protocol  = "ICMP"
        sources   = ["0.0.0.0/0"]
      },
    ],
    # SSH (22) und k8s-API (6443) nur von konfigurierten Quellen, sonst dicht
    length(var.ssh_allowed_sources) > 0 ? tolist([
      {
        action            = "ACCEPT"
        direction         = "INGRESS"
        protocol          = "TCP"
        destination_ports = "22"
        sources           = var.ssh_allowed_sources
      },
      {
        action            = "ACCEPT"
        direction         = "INGRESS"
        protocol          = "TCP"
        destination_ports = "6443"
        sources           = var.ssh_allowed_sources
      },
    ]) : tolist([]),
    # bei AAAA auch IPv6-Regeln (ICMPv6 fuer PMTUD/Neighbor Discovery)
    var.server_ipv6 != "" ? tolist([
      {
        action            = "ACCEPT"
        direction         = "INGRESS"
        protocol          = "TCP"
        destination_ports = "80"
        sources           = ["::/0"]
      },
      {
        action            = "ACCEPT"
        direction         = "INGRESS"
        protocol          = "TCP"
        destination_ports = "443"
        sources           = ["::/0"]
      },
      {
        action    = "ACCEPT"
        direction = "INGRESS"
        protocol  = "ICMPv6"
        sources   = ["::/0"]
      },
    ]) : tolist([]),
  )
}

resource "netcup_scp_server_interface_firewall" "this" {
  server_id       = var.netcup_server_id
  mac             = local.primary_interface.mac
  active          = true
  user_policy_ids = [netcup_scp_user_firewall_policy.web.id]

  # Nur das primaere Interface bekommt die Policy

  # fail-closed: implizite Ingress-Regel muss auf DROP_ALL schalten (default-deny)
  lifecycle {
    postcondition {
      condition     = self.ingress_implicit_rule == "DROP_ALL"
      error_message = "netcup hat die implizite Ingress-Regel nicht auf DROP_ALL gesetzt — default-deny waere nicht aktiv"
    }
  }
}

# --- SSH-Key im SCP hinterlegen ---

resource "netcup_scp_user_ssh_key" "this" {
  user_id = var.netcup_user_id
  name    = var.ssh_key_name
  key     = var.ssh_public_key
}
