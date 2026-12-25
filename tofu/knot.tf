# Tangled knot (NixOS, ../nix/hosts/knot.nix): git server for repos on
# tangled.org. Always on. HTTP on 5555, git over SSH on 2222. Repos and keys
# persist under /var/lib/knot and /var/lib/knot-key in the CT.

resource "proxmox_virtual_environment_container" "knot" {
  node_name = var.pve_node
  vm_id     = 110

  description  = "Tangled knot, git server (NixOS, managed by homelab-core)"
  unprivileged = true

  features {
    nesting = true
  }

  cpu {
    cores = 2
  }

  memory {
    dedicated = 1024
    swap      = 4096
  }

  disk {
    datastore_id = var.datastore
    size         = 20
  }

  network_interface {
    name = "eth0"
  }

  initialization {
    hostname = "knot"

    ip_config {
      ipv4 {
        address = var.knot_ip
        gateway = var.lan_gateway
      }
    }
    # user + SSH key come from ../nix/modules/base.nix.
  }

  operating_system {
    template_file_id = var.nixos_ct_template
    type             = "unmanaged"
  }

  startup {
    order = 3
  }
}
