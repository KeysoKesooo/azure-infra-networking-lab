# ---------------------------------------------------------------------------
# General
# ---------------------------------------------------------------------------
variable "subscription_id" {
  description = "Azure subscription ID. Leave null to use the ARM_SUBSCRIPTION_ID environment variable."
  type        = string
  default     = null
}

variable "location" {
  description = "Azure region (short name, e.g. southeastasia, eastus)."
  type        = string
  default     = "southeastasia"

  validation {
    condition     = can(regex("^[a-z0-9]+$", var.location))
    error_message = "Use the short region name, e.g. \"southeastasia\" (lowercase, no spaces)."
  }
}

variable "prefix" {
  description = "Short name used in every resource name and as the 'project' tag (3-10 lowercase letters/digits)."
  type        = string
  default     = "netlab"

  validation {
    condition     = can(regex("^[a-z0-9]{3,10}$", var.prefix))
    error_message = "prefix must be 3-10 lowercase letters or digits."
  }
}

# ---------------------------------------------------------------------------
# Governance / tags
# ---------------------------------------------------------------------------
variable "environment" {
  description = "Value of the 'environment' tag."
  type        = string
  default     = "lab"
}

variable "owner" {
  description = "Value of the 'owner' tag (team or person accountable for the resources)."
  type        = string
  default     = "cloud-team"
}

variable "cost_center" {
  description = "Value of the 'cost-center' tag used for cost reporting."
  type        = string
  default     = "it-lab"
}

variable "extra_tags" {
  description = "Additional tags merged into every resource."
  type        = map(string)
  default     = {}
}

variable "monthly_budget" {
  description = "Monthly budget (in your billing currency) for resources tagged project=<prefix>. 0 disables the budget."
  type        = number
  default     = 20
}

variable "enable_delete_lock" {
  description = "Put a CanNotDelete lock on the network resource group."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------------------
# Network
# ---------------------------------------------------------------------------
variable "hub_vnet_cidr" {
  description = "Address space of the hub VNet."
  type        = string
  default     = "10.10.0.0/16"
}

variable "hub_public_subnet_cidr" {
  description = "Hub public subnet (jumpbox / egress NVA)."
  type        = string
  default     = "10.10.1.0/24"
}

variable "spoke_vnet_cidr" {
  description = "Address space of the spoke (workload) VNet."
  type        = string
  default     = "10.20.0.0/16"
}

variable "web_subnet_cidr" {
  description = "Spoke public subnet (web tier)."
  type        = string
  default     = "10.20.1.0/24"
}

variable "app_subnet_cidr" {
  description = "Spoke private subnet (app tier, no public IPs, egress forced through the hub NVA)."
  type        = string
  default     = "10.20.2.0/24"
}

variable "admin_ip" {
  description = "Your public IPv4 address (no /32). Only this IP can SSH to the jumpbox and reach the storage account."
  type        = string

  validation {
    condition     = can(regex("^(\\d{1,3}\\.){3}\\d{1,3}$", var.admin_ip))
    error_message = "admin_ip must be a plain IPv4 address, e.g. \"203.0.113.10\"."
  }
}

# ---------------------------------------------------------------------------
# Compute
# ---------------------------------------------------------------------------
variable "vm_size" {
  description = "Size for all three VMs."
  type        = string
  default     = "Standard_B1ms"
}

variable "admin_username" {
  description = "Admin username on the Linux VMs."
  type        = string
  default     = "azureuser"
}

variable "ssh_public_key_path" {
  description = "Path to the SSH public key installed on the VMs."
  type        = string
  default     = "~/.ssh/id_rsa.pub"
}

variable "auto_shutdown_time" {
  description = "Daily auto-shutdown time (HHMM, 24h clock)."
  type        = string
  default     = "1900"
}

variable "auto_shutdown_timezone" {
  description = "Windows time zone ID for the auto-shutdown schedule."
  type        = string
  default     = "Singapore Standard Time"
}

# ---------------------------------------------------------------------------
# Monitoring
# ---------------------------------------------------------------------------
variable "alert_email" {
  description = "Email address that receives Azure Monitor alerts and budget notifications."
  type        = string
}

variable "log_retention_days" {
  description = "Log Analytics retention in days."
  type        = number
  default     = 30
}

# ---------------------------------------------------------------------------
# RBAC (object IDs of Entra ID users or groups - all optional)
# ---------------------------------------------------------------------------
variable "network_admin_principal_ids" {
  description = "Principals granted Network Contributor on the network resource group."
  type        = list(string)
  default     = []
}

variable "vm_operator_principal_ids" {
  description = "Principals granted the custom 'VM Operator' role (start/stop/restart only) on the workload resource group."
  type        = list(string)
  default     = []
}

variable "reader_principal_ids" {
  description = "Principals granted Reader on all lab resource groups."
  type        = list(string)
  default     = []
}
