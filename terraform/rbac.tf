# Role-based access control - least privilege at the narrowest useful scope.

# Custom role: operators can power-cycle and inspect the lab VMs, but cannot change, resize or delete them.
resource "azurerm_role_definition" "vm_operator" {
  name        = "${var.prefix} VM Operator (${random_string.suffix.result})"
  scope       = azurerm_resource_group.this["workload"].id
  description = "Start, stop, restart and view the lab VMs - no create, modify or delete."

  permissions {
    actions = [
      "Microsoft.Compute/virtualMachines/read",
      "Microsoft.Compute/virtualMachines/instanceView/read",
      "Microsoft.Compute/virtualMachines/start/action",
      "Microsoft.Compute/virtualMachines/restart/action",
      "Microsoft.Compute/virtualMachines/powerOff/action",
      "Microsoft.Compute/virtualMachines/deallocate/action",
      "Microsoft.Network/networkInterfaces/read",
      "Microsoft.Network/publicIPAddresses/read",
      "Microsoft.Resources/subscriptions/resourceGroups/read",
      "Microsoft.Insights/metrics/read",
    ]
    not_actions = []
  }

  assignable_scopes = [azurerm_resource_group.this["workload"].id]
}

# The app VM's managed identity may only read/write blobs in ONE container - no account keys involved.
resource "azurerm_role_assignment" "app_vm_blob_writer" {
  scope                = "${azurerm_storage_account.lab.id}/blobServices/default/containers/${azurerm_storage_container.heartbeats.name}"
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_linux_virtual_machine.vm["app"].identity[0].principal_id
  principal_type       = "ServicePrincipal"
}

# Optional human/group assignments (pass Entra ID object IDs in terraform.tfvars)
resource "azurerm_role_assignment" "network_admins" {
  for_each = toset(var.network_admin_principal_ids)

  scope                = azurerm_resource_group.this["network"].id
  role_definition_name = "Network Contributor"
  principal_id         = each.value
}

resource "azurerm_role_assignment" "vm_operators" {
  for_each = toset(var.vm_operator_principal_ids)

  scope              = azurerm_resource_group.this["workload"].id
  role_definition_id = azurerm_role_definition.vm_operator.role_definition_resource_id
  principal_id       = each.value
}

resource "azurerm_role_assignment" "readers" {
  for_each = {
    for pair in setproduct(var.reader_principal_ids, keys(local.resource_groups)) :
    "${pair[0]}-${pair[1]}" => { principal_id = pair[0], rg = pair[1] }
  }

  scope                = azurerm_resource_group.this[each.value.rg].id
  role_definition_name = "Reader"
  principal_id         = each.value.principal_id
}
