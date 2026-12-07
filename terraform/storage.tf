# Hardened storage account: HTTPS + TLS 1.2 only, no public blobs, firewall default-deny.
# Only the private app subnet (service endpoint) and your admin IP can reach it.

resource "azurerm_storage_account" "lab" {
  name                     = "st${var.prefix}${random_string.suffix.result}"
  resource_group_name      = azurerm_resource_group.this["workload"].name
  location                 = var.location
  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = "LRS"
  access_tier              = "Hot"

  https_traffic_only_enabled      = true
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false

  blob_properties {
    versioning_enabled = true

    delete_retention_policy {
      days = 7
    }

    container_delete_retention_policy {
      days = 7
    }
  }

  network_rules {
    default_action             = "Deny"
    bypass                     = ["AzureServices", "Logging", "Metrics"]
    ip_rules                   = [var.admin_ip]
    virtual_network_subnet_ids = [azurerm_subnet.app.id]
  }

  tags = merge(local.tags, { "role" = "storage" })
}

resource "azurerm_storage_container" "heartbeats" {
  name                  = "heartbeats"
  storage_account_id    = azurerm_storage_account.lab.id
  container_access_type = "private"
}

# Cost control: cool down and expire old data automatically
resource "azurerm_storage_management_policy" "lab" {
  storage_account_id = azurerm_storage_account.lab.id

  rule {
    name    = "tier-and-expire-heartbeats"
    enabled = true

    filters {
      blob_types   = ["blockBlob"]
      prefix_match = ["heartbeats/"]
    }

    actions {
      base_blob {
        tier_to_cool_after_days_since_modification_greater_than = 30
        delete_after_days_since_modification_greater_than       = 90
      }

      version {
        delete_after_days_since_creation = 7
      }
    }
  }
}
