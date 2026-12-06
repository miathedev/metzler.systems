# outputs.tf: kontrollierte Rueckgabewerte nach apply (liegen auch im Remote State)

output "server_ipv4" {
  description = "Primaere IPv4 des netcup-Servers, aus der SCP-API gelesen"
  value       = local.server_ipv4
  # sensitive: IP im Plan redigiert (nach Cutover via DNS ohnehin oeffentlich)
  sensitive = true
}

output "fqdn" {
  description = "FQDN des k3s-Servers (Hostname und rDNS)"
  value       = local.fqdn
}

output "dns_zone_id" {
  description = "ID der Hetzner-DNS-Zone"
  value       = data.hcloud_zone.this.id
}
