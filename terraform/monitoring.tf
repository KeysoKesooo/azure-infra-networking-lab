# Azure Monitor:
#   - Log Analytics workspace (with a daily ingestion cap as a cost guardrail)
#   - Diagnostic settings: NSGs, VNets and blob storage -> Log Analytics
#   - Azure Monitor Agent + data collection rule: VM performance counters and syslog
#   - Alerts -> email action group: CPU, memory, failed SSH logins, NSG rule changes

locals {
  monitoring_rg = azurerm_resource_group.this["monitoring"].name

  diagnostic_targets = {
    "nsg-public"   = azurerm_network_security_group.public.id
    "nsg-web"      = azurerm_network_security_group.web.id
    "nsg-app"      = azurerm_network_security_group.app.id
    "vnet-hub"     = azurerm_virtual_network.hub.id
    "vnet-spoke"   = azurerm_virtual_network.spoke.id
    "storage-blob" = "${azurerm_storage_account.lab.id}/blobServices/default"
  }
}

resource "azurerm_log_analytics_workspace" "lab" {
  name                = "log-${var.prefix}-${random_string.suffix.result}"
  location            = var.location
  resource_group_name = local.monitoring_rg
  sku                 = "PerGB2018"
  retention_in_days   = var.log_retention_days
  daily_quota_gb      = 1
  tags                = local.tags
}

resource "azurerm_monitor_action_group" "ops" {
  name                = "ag-${var.prefix}-ops"
  resource_group_name = local.monitoring_rg
  short_name          = substr("${var.prefix}ops", 0, 12)
  tags                = local.tags

  email_receiver {
    name                    = "ops-email"
    email_address           = var.alert_email
    use_common_alert_schema = true
  }
}

# ---------------------------------------------------------------------------
# Diagnostic settings - every available log category and metric, discovered per resource
# ---------------------------------------------------------------------------
data "azurerm_monitor_diagnostic_categories" "this" {
  for_each    = local.diagnostic_targets
  resource_id = each.value
}

resource "azurerm_monitor_diagnostic_setting" "this" {
  for_each = local.diagnostic_targets

  name                       = "diag-to-log-analytics"
  target_resource_id         = each.value
  log_analytics_workspace_id = azurerm_log_analytics_workspace.lab.id

  dynamic "enabled_log" {
    for_each = data.azurerm_monitor_diagnostic_categories.this[each.key].log_category_types
    content {
      category = enabled_log.value
    }
  }

  dynamic "metric" {
    for_each = data.azurerm_monitor_diagnostic_categories.this[each.key].metrics
    content {
      category = metric.value
    }
  }
}

# ---------------------------------------------------------------------------
# Guest monitoring - Azure Monitor Agent + data collection rule
# ---------------------------------------------------------------------------
resource "azurerm_monitor_data_collection_rule" "linux" {
  name                = "dcr-${var.prefix}-linux"
  location            = var.location
  resource_group_name = local.monitoring_rg
  kind                = "Linux"
  tags                = local.tags

  destinations {
    log_analytics {
      name                  = "law"
      workspace_resource_id = azurerm_log_analytics_workspace.lab.id
    }
  }

  data_flow {
    streams      = ["Microsoft-Perf", "Microsoft-Syslog"]
    destinations = ["law"]
  }

  data_sources {
    performance_counter {
      name                          = "perf-core"
      streams                       = ["Microsoft-Perf"]
      sampling_frequency_in_seconds = 60
      counter_specifiers = [
        "Processor(*)\\% Processor Time",
        "Memory(*)\\% Used Memory",
        "Memory(*)\\Available MBytes Memory",
        "Logical Disk(*)\\% Used Space",
        "Network(*)\\Total Bytes Received",
        "Network(*)\\Total Bytes Transmitted",
      ]
    }

    syslog {
      name           = "syslog-core"
      streams        = ["Microsoft-Syslog"]
      facility_names = ["auth", "authpriv", "daemon", "syslog", "user"]
      log_levels     = ["Info", "Notice", "Warning", "Error", "Critical", "Alert", "Emergency"]
    }
  }
}

resource "azurerm_virtual_machine_extension" "ama" {
  for_each = local.vms

  name                       = "AzureMonitorLinuxAgent"
  virtual_machine_id         = azurerm_linux_virtual_machine.vm[each.key].id
  publisher                  = "Microsoft.Azure.Monitor"
  type                       = "AzureMonitorLinuxAgent"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true
  automatic_upgrade_enabled  = true
  tags                       = local.tags
}

resource "azurerm_monitor_data_collection_rule_association" "vm" {
  for_each = local.vms

  name                    = "dcra-${var.prefix}-${each.key}"
  target_resource_id      = azurerm_linux_virtual_machine.vm[each.key].id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.linux.id
}

# ---------------------------------------------------------------------------
# Alerts
# ---------------------------------------------------------------------------
resource "azurerm_monitor_metric_alert" "vm_cpu_high" {
  name                     = "alert-${var.prefix}-vm-cpu-high"
  resource_group_name      = local.monitoring_rg
  scopes                   = [for vm in azurerm_linux_virtual_machine.vm : vm.id]
  target_resource_type     = "Microsoft.Compute/virtualMachines"
  target_resource_location = var.location
  description              = "Average CPU above 80% for 5 minutes on a lab VM."
  severity                 = 2
  frequency                = "PT1M"
  window_size              = "PT5M"
  tags                     = local.tags

  criteria {
    metric_namespace = "Microsoft.Compute/virtualMachines"
    metric_name      = "Percentage CPU"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = 80
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }
}

resource "azurerm_monitor_metric_alert" "vm_memory_low" {
  name                     = "alert-${var.prefix}-vm-memory-low"
  resource_group_name      = local.monitoring_rg
  scopes                   = [for vm in azurerm_linux_virtual_machine.vm : vm.id]
  target_resource_type     = "Microsoft.Compute/virtualMachines"
  target_resource_location = var.location
  description              = "Less than 150 MB of available memory for 5 minutes on a lab VM."
  severity                 = 2
  frequency                = "PT1M"
  window_size              = "PT5M"
  tags                     = local.tags

  criteria {
    metric_namespace = "Microsoft.Compute/virtualMachines"
    metric_name      = "Available Memory Bytes"
    aggregation      = "Average"
    operator         = "LessThan"
    threshold        = 157286400
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }
}

resource "azurerm_monitor_scheduled_query_rules_alert_v2" "ssh_failed_logins" {
  name                  = "alert-${var.prefix}-ssh-failed-logins"
  resource_group_name   = local.monitoring_rg
  location              = var.location
  description           = "More than 10 failed SSH logins in 15 minutes (syslog collected by the Azure Monitor Agent)."
  severity              = 2
  evaluation_frequency  = "PT5M"
  window_duration       = "PT15M"
  scopes                = [azurerm_log_analytics_workspace.lab.id]
  skip_query_validation = true # the Syslog table only exists after the first records arrive
  tags                  = local.tags

  criteria {
    query                   = <<-KQL
      Syslog
      | where Facility in ("auth", "authpriv")
      | where SyslogMessage has_any ("Failed password", "Invalid user", "authentication failure")
    KQL
    time_aggregation_method = "Count"
    operator                = "GreaterThan"
    threshold               = 10

    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  action {
    action_groups = [azurerm_monitor_action_group.ops.id]
  }
}

resource "azurerm_monitor_activity_log_alert" "nsg_rule_changes" {
  name                = "alert-${var.prefix}-nsg-rule-changed"
  resource_group_name = local.monitoring_rg
  location            = "global"
  scopes              = [azurerm_resource_group.this["network"].id]
  description         = "An NSG security rule was created, changed or deleted in the network resource group."
  tags                = local.tags

  criteria {
    category      = "Administrative"
    resource_type = "Microsoft.Network/networkSecurityGroups/securityRules"
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }
}
