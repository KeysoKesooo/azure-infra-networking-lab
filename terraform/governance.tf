# Governance and cost management:
#   - Azure Policy: resources may only be created in the lab region; storage must use secure transfer
#   - CanNotDelete lock on the network resource group
#   - Monthly budget filtered by the 'project' tag, with forecast + actual email alerts
# (Tags themselves are applied to every resource via local.tags; VM auto-shutdown lives in compute.tf.)

data "azurerm_policy_definition" "allowed_locations" {
  display_name = "Allowed locations"
}

data "azurerm_policy_definition" "storage_secure_transfer" {
  display_name = "Secure transfer to storage accounts should be enabled"
}

resource "azurerm_resource_group_policy_assignment" "allowed_locations" {
  for_each = azurerm_resource_group.this

  name                 = "allowed-locations"
  display_name         = "Allowed locations - ${each.value.name}"
  resource_group_id    = each.value.id
  policy_definition_id = data.azurerm_policy_definition.allowed_locations.id

  parameters = jsonencode({
    listOfAllowedLocations = { value = [var.location] }
  })
}

resource "azurerm_resource_group_policy_assignment" "storage_secure_transfer" {
  name                 = "storage-secure-transfer"
  display_name         = "Audit: storage accounts must use secure transfer"
  resource_group_id    = azurerm_resource_group.this["workload"].id
  policy_definition_id = data.azurerm_policy_definition.storage_secure_transfer.id
}

# Created after (and therefore destroyed before) everything in the network RG,
# so `terraform destroy` can still clean up.
resource "azurerm_management_lock" "network" {
  count = var.enable_delete_lock ? 1 : 0

  name       = "lock-${var.prefix}-network-cannotdelete"
  scope      = azurerm_resource_group.this["network"].id
  lock_level = "CanNotDelete"
  notes      = "Protects the core network from accidental deletion."

  depends_on = [
    azurerm_virtual_network.hub,
    azurerm_virtual_network.spoke,
    azurerm_subnet.hub_public,
    azurerm_subnet.web,
    azurerm_subnet.app,
    azurerm_virtual_network_peering.hub_to_spoke,
    azurerm_virtual_network_peering.spoke_to_hub,
    azurerm_network_security_group.public,
    azurerm_network_security_group.web,
    azurerm_network_security_group.app,
    azurerm_subnet_network_security_group_association.public,
    azurerm_subnet_network_security_group_association.web,
    azurerm_subnet_network_security_group_association.app,
    azurerm_route_table.app,
    azurerm_subnet_route_table_association.app,
    azurerm_monitor_diagnostic_setting.this,
    azurerm_resource_group_policy_assignment.allowed_locations,
    azurerm_role_assignment.network_admins,
    azurerm_role_assignment.readers,
  ]
}

resource "azurerm_consumption_budget_subscription" "lab" {
  count = var.monthly_budget > 0 ? 1 : 0

  name            = "budget-${var.prefix}"
  subscription_id = data.azurerm_subscription.current.id
  amount          = var.monthly_budget
  time_grain      = "Monthly"

  time_period {
    start_date = formatdate("YYYY-MM-01'T'00:00:00Z", timestamp())
  }

  # Cost management by tag: only spend on resources tagged project=<prefix> counts
  filter {
    tag {
      name   = "project"
      values = [var.prefix]
    }
  }

  notification {
    enabled        = true
    threshold      = 80
    operator       = "GreaterThan"
    threshold_type = "Forecasted"
    contact_emails = [var.alert_email]
  }

  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThanOrEqualTo"
    threshold_type = "Actual"
    contact_emails = [var.alert_email]
  }

  lifecycle {
    ignore_changes = [time_period]
  }
}
