# import.tf: config-driven Adoption des bestehenden netcup-Servers.
import {
  to = netcup_scp_server.this
  id = tostring(var.netcup_server_id)
}

# Bestehende DNS-RRsets adoptieren
import {
  to = hcloud_zone_rrset.apex_a
  id = "${var.domain}/@/A"
}

import {
  to = hcloud_zone_rrset.www_a
  id = "${var.domain}/www/A"
}
