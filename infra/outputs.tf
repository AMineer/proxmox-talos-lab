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

output "dns_server" {
  value = var.storage_vm.ip
}

output "externaldns_tsig_secret" {
  description = "Load into the cluster with: tofu output -raw externaldns_tsig_secret | kubectl -n external-dns create secret generic external-dns-tsig --from-file=secret=/dev/stdin"
  value       = random_bytes.tsig.base64
  sensitive   = true
}

output "vault_addr" {
  value = "http://${var.vault_vm.ip}:8200"
}
