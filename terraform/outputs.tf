output "resource_groups" {
  description = "Lab resource groups by tier."
  value       = { for tier, rg in azurerm_resource_group.this : tier => rg.name }
}

output "network_resource_group" {
  value = azurerm_resource_group.this["network"].name
}

output "workload_resource_group" {
  value = azurerm_resource_group.this["workload"].name
}

output "web_url" {
  description = "Public web tier (proxies /api/ to the private app tier)."
  value       = "http://${azurerm_public_ip.vm["web"].ip_address}"
}

output "jumpbox_public_ip" {
  description = "Public IP of the hub jumpbox/NVA - also the egress IP of the private subnet."
  value       = azurerm_public_ip.vm["nva"].ip_address
}

output "private_ips" {
  value = {
    nva = local.nva_private_ip
    web = local.web_private_ip
    app = local.app_private_ip
  }
}

output "ssh_commands" {
  description = "The jumpbox is the only SSH entry point; web and app are reached through it."
  value = {
    jumpbox = "ssh ${var.admin_username}@${azurerm_public_ip.vm["nva"].ip_address}"
    web     = "ssh -J ${var.admin_username}@${azurerm_public_ip.vm["nva"].ip_address} ${var.admin_username}@${local.web_private_ip}"
    app     = "ssh -J ${var.admin_username}@${azurerm_public_ip.vm["nva"].ip_address} ${var.admin_username}@${local.app_private_ip}"
  }
}

output "app_nic_name" {
  value = azurerm_network_interface.vm["app"].name
}

output "app_vm_principal_id" {
  description = "Object ID of the app VM's system-assigned managed identity."
  value       = azurerm_linux_virtual_machine.vm["app"].identity[0].principal_id
}

output "storage_account_name" {
  value = azurerm_storage_account.lab.name
}

output "log_analytics_workspace_id" {
  description = "Workspace (customer) ID for `az monitor log-analytics query -w <id>`."
  value       = azurerm_log_analytics_workspace.lab.workspace_id
}
