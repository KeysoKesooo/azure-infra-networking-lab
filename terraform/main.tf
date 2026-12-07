# Azure Cloud Infrastructure & Networking Lab
#
# Resource groups split by responsibility (governance boundary for RBAC, policy, locks and cost):
#   rg-<prefix>-network     VNets, subnets, NSGs, route table, peering   (CanNotDelete lock)
#   rg-<prefix>-workload    VMs, NICs, public IPs, storage account
#   rg-<prefix>-monitoring  Log Analytics, data collection rule, action group, alerts

data "azurerm_client_config" "current" {}

data "azurerm_subscription" "current" {}

# Keeps globally-unique names (storage account, workspace, custom role) collision-free
resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  tags = merge(
    {
      "project"     = var.prefix
      "environment" = var.environment
      "owner"       = var.owner
      "cost-center" = var.cost_center
      "managed-by"  = "terraform"
    },
    var.extra_tags
  )

  resource_groups = {
    network    = "rg-${var.prefix}-network"
    workload   = "rg-${var.prefix}-workload"
    monitoring = "rg-${var.prefix}-monitoring"
  }

  # Static private IPs (first usable address in each subnet)
  nva_private_ip = cidrhost(var.hub_public_subnet_cidr, 4)
  web_private_ip = cidrhost(var.web_subnet_cidr, 4)
  app_private_ip = cidrhost(var.app_subnet_cidr, 4)
}

resource "azurerm_resource_group" "this" {
  for_each = local.resource_groups

  name     = each.value
  location = var.location
  tags     = merge(local.tags, { "tier" = each.key })
}
