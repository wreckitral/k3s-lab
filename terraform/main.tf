terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "0.9.9"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}

variable "ubuntu_image" {
  type    = string
  default = "https://cloud-images.ubuntu.com/minimal/releases/resolute/release-20261124/ubuntu-26.04-minimal-cloudimg-amd64.img"
}

variable "nodes" {
  type = map(object({
    ip  = string
    mac = string
  }))
  default = {
    node1 = { ip = "192.168.150.11", mac = "52:54:00:15:00:11" }
    node2 = { ip = "192.168.150.12", mac = "52:54:00:15:00:12" }
    node3 = { ip = "192.168.150.13", mac = "52:54:00:15:00:13" }
  }
}

variable "ssh_public_key_file" {
  type    = string
  default = "~/.ssh/k3s-lab.pub"
}

variable "gateway" {
  type    = string
  default = "192.168.150.1"
}

# Storage: one shared Ubuntu image, one thin disk per node on top of it
resource "libvirt_pool" "k3s" {
  name = "k3s"
  type = "dir"

  target = {
    path = "/var/lib/libvirt/images/k3s"
  }
}

resource "libvirt_volume" "ubuntu_base" {
  name = "ubuntu-26.04-base.qcow2"
  pool = libvirt_pool.k3s.name

  target = {
    format = {
      type = "qcow2"
    }
  }

  create = {
    content = {
      url = var.ubuntu_image
    }
  }
}

resource "libvirt_volume" "node_disk" {
  for_each = var.nodes

  name     = "${each.key}.qcow2"
  pool     = libvirt_pool.k3s.name
  capacity = 30 * 1024 * 1024 * 1024

  target = {
    format = {
      type = "qcow2"
    }
  }

  backing_store = {
    path = libvirt_volume.ubuntu_base.path
    format = {
      type = "qcow2"
    }
  }
}

# Network: private, with internet access through NAT
resource "libvirt_network" "k3s" {
  name      = "k3s"
  autostart = true

  forward = {
    mode = "nat"
  }

  ips = [
    {
      address = var.gateway
      netmask = "255.255.255.0"
    }
  ]
}

# First-boot setup: hostname, login user, fixed address
resource "libvirt_cloudinit_disk" "node" {
  for_each = var.nodes

  name = "${each.key}-cloudinit"

  user_data = <<-EOF
    #cloud-config
    hostname: ${each.key}
    ssh_pwauth: false
    users:
      - name: devops
        groups: [sudo]
        shell: /bin/bash
        sudo: "ALL=(ALL) NOPASSWD:ALL"
        ssh_authorized_keys:
          - ${trimspace(file(pathexpand(var.ssh_public_key_file)))}
  EOF

  meta_data = <<-EOF
    instance-id: ${each.key}
    local-hostname: ${each.key}
  EOF

  network_config = <<-EOF
    version: 2
    ethernets:
      lan0:
        match:
          macaddress: "${each.value.mac}"
        set-name: lan0
        addresses: [${each.value.ip}/24]
        routes:
          - to: default
            via: ${var.gateway}
        nameservers:
          addresses: [${var.gateway}]
  EOF
}

resource "libvirt_volume" "cloudinit" {
  for_each = var.nodes

  name = "${each.key}-cloudinit.iso"
  pool = libvirt_pool.k3s.name

  create = {
    content = {
      url = libvirt_cloudinit_disk.node[each.key].path
    }
  }
}

# The virtual machines
resource "libvirt_domain" "node" {
  for_each = var.nodes

  name        = each.key
  type        = "kvm"
  vcpu        = 2
  memory      = 2816
  memory_unit = "MiB"
  running     = true

  cpu = {
    mode = "host-passthrough"
  }

  features = {
    acpi = true
  }

  os = {
    type         = "hvm"
    type_arch    = "x86_64"
    type_machine = "q35"
  }

  devices = {
    disks = [
      {
        source = {
          volume = {
            pool   = libvirt_volume.node_disk[each.key].pool
            volume = libvirt_volume.node_disk[each.key].name
          }
        }
        target = {
          bus = "virtio"
          dev = "vda"
        }
        driver = {
          type = "qcow2"
        }
      },
      {
        source = {
          volume = {
            pool   = libvirt_volume.cloudinit[each.key].pool
            volume = libvirt_volume.cloudinit[each.key].name
          }
        }
        target = {
          bus = "virtio"
          dev = "vdb"
        }
      }
    ]

    interfaces = [
      {
        model = {
          type = "virtio"
        }
        mac = {
          address = each.value.mac
        }
        source = {
          network = {
            network = libvirt_network.k3s.name
          }
        }
      }
    ]

    consoles = [
      {
        target = {
          type = "serial"
          port = 0
        }
      }
    ]
  }
}
