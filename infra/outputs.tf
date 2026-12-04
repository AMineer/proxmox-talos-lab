output "controlplane_ip" {
  value = local.cp_ip
}

output "node_ips" {
  value = { for k, v in var.nodes : k => v.ip }
}

output "nfs_server" {
  value = "${var.storage_vm.ip}:/exports/k8s"
}

output "talos_schematic_id" {
  value = talos_image_factory_schematic.this.id
}

output "next_steps" {
  value = <<-EOT
    export KUBECONFIG=$PWD/../.out/kubeconfig TALOSCONFIG=$PWD/../.out/talosconfig
    ../bootstrap/bootstrap.sh
  EOT
}
