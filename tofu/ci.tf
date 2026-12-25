# CI runner box (NixOS, ../nix/hosts/ci.nix). Always on, so queued jobs start
# right away. Builds fill the nix store, hence the bigger disk.

resource "proxmox_virtual_environment_container" "ci" {
  node_name = var.pve_node
  vm_id     = 107

  description  = "CI runners (NixOS, managed by homelab-core)"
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
    size         = 40
  }

  network_interface {
    name = "eth0"
  }

  initialization {
    hostname = "ci"

    ip_config {
      ipv4 {
        address = var.ci_ip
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
