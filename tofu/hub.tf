# Hub (NixOS, ../nix/hosts/hub.nix): starts and steers AI coding sessions on my
# machines through Rex. Always on, and its own tailnet node.

resource "proxmox_virtual_environment_container" "hub" {
  node_name = var.pve_node
  vm_id     = 108

  description  = "Hub for AI coding sessions (NixOS, managed by homelab-core)"
  unprivileged = true

  features {
    nesting = true
  }

  cpu {
    cores = 4
  }

  memory {
    dedicated = 4096
    swap      = 4096
  }

  disk {
    datastore_id = var.datastore
    size         = 20
  }

  # tailscaled needs it for its network interface
  device_passthrough {
    path = "/dev/net/tun"
    mode = "0666"
  }

  network_interface {
    name = "eth0"
  }

  initialization {
    hostname = "hub"

    ip_config {
      ipv4 {
        address = var.hub_ip
        gateway = var.lan_gateway
      }
    }
    # users + SSH key come from ../nix/hosts/hub.nix and ../nix/modules/base.nix.
  }

  operating_system {
    template_file_id = var.nixos_ct_template
    type             = "unmanaged"
  }

  startup {
    order = 3
  }
}
