# workbox: Ubuntu desktop LXC (TigerVNC on :5901) with the iGPU, /dev/kvm and
# sound passed in. Not NixOS, so nothing in nix/ configures it; it was created by
# hand and imported here:
#   tofu -chdir=tofu import proxmox_virtual_environment_container.workbox pve/120
#
# The kvm, sound and apparmor lines are raw lxc.* keys the provider can't
# manage. They live only in /etc/pve/lxc/120.conf, so a recreate loses them:
#   lxc.cgroup2.devices.allow: c 10:232 rwm
#   lxc.mount.entry: /dev/kvm dev/kvm none bind,optional,create=file
#   lxc.apparmor.profile: unconfined
#   lxc.mount.entry: /dev/null sys/module/apparmor/parameters/enabled none bind 0 0
#   lxc.cgroup2.devices.allow: c 116:* rwm
#   lxc.mount.entry: /dev/snd dev/snd none bind,optional,create=dir

resource "proxmox_virtual_environment_container" "workbox" {
  node_name = var.pve_node
  vm_id     = 120

  unprivileged = false

  console {
    enabled   = true
    tty_count = 2
    type      = "tty"
  }

  features {
    nesting = true
    keyctl  = true
  }

  cpu {
    cores = 6
  }

  memory {
    dedicated = 14336
    swap      = 8192
  }

  disk {
    datastore_id = var.datastore
    size         = 60
  }

  device_passthrough {
    path = "/dev/dri/renderD128"
    gid  = 991
    mode = "0660"
  }

  network_interface {
    name        = "eth0"
    mac_address = "BC:24:11:11:B2:2A"
  }

  initialization {
    # the live hostname; the tailnet service is called workbox because a laptop already uses "work"
    hostname = "work"

    ip_config {
      ipv4 {
        address = var.workbox_ip
        gateway = var.lan_gateway
      }
    }
  }

  operating_system {
    template_file_id = "local:vztmpl/ubuntu-26.04-standard_26.04-1_amd64.tar.zst"
    type             = "ubuntu"
  }

  lifecycle {
    ignore_changes = [operating_system, initialization[0].user_account]
  }
}
