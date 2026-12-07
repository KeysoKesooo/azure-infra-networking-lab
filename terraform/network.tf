# Hub-and-spoke network
#
#   vnet-<prefix>-hub    10.10.0.0/16
#     snet-public        10.10.1.0/24   jumpbox + egress NVA (public IP, SSH from admin IP only)
#   vnet-<prefix>-spoke  10.20.0.0/16
#     snet-web           10.20.1.0/24   public tier: nginx (HTTP from the internet)
#     snet-app           10.20.2.0/24   private tier: API on :8080, no public IPs,
#                                       0.0.0.0/0 routed through the hub NVA

locals {
  network_rg = azurerm_resource_group.this["network"].name
}

# ---------------------------------------------------------------------------
# Virtual networks and subnets
# ---------------------------------------------------------------------------
resource "azurerm_virtual_network" "hub" {
  name                = "vnet-${var.prefix}-hub"
  location            = var.location
  resource_group_name = local.network_rg
  address_space       = [var.hub_vnet_cidr]
  tags                = local.tags
}

resource "azurerm_virtual_network" "spoke" {
  name                = "vnet-${var.prefix}-spoke"
  location            = var.location
  resource_group_name = local.network_rg
  address_space       = [var.spoke_vnet_cidr]
  tags                = local.tags
}

resource "azurerm_subnet" "hub_public" {
  name                 = "snet-public"
  resource_group_name  = local.network_rg
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = [var.hub_public_subnet_cidr]
}

resource "azurerm_subnet" "web" {
  name                 = "snet-web"
  resource_group_name  = local.network_rg
  virtual_network_name = azurerm_virtual_network.spoke.name
  address_prefixes     = [var.web_subnet_cidr]
}

resource "azurerm_subnet" "app" {
  name                 = "snet-app"
  resource_group_name  = local.network_rg
  virtual_network_name = azurerm_virtual_network.spoke.name
  address_prefixes     = [var.app_subnet_cidr]

  # Storage traffic stays on the Azure backbone and is the only subnet the storage firewall trusts
  service_endpoints = ["Microsoft.Storage"]

  # Truly private: no implicit internet access - egress only through the hub NVA (route table below)
  default_outbound_access_enabled = false
}

# ---------------------------------------------------------------------------
# Hub <-> spoke peering (forwarded traffic allowed so the NVA can route spoke egress)
# ---------------------------------------------------------------------------
resource "azurerm_virtual_network_peering" "hub_to_spoke" {
  name                         = "peer-hub-to-spoke"
  resource_group_name          = local.network_rg
  virtual_network_name         = azurerm_virtual_network.hub.name
  remote_virtual_network_id    = azurerm_virtual_network.spoke.id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
}

resource "azurerm_virtual_network_peering" "spoke_to_hub" {
  name                         = "peer-spoke-to-hub"
  resource_group_name          = local.network_rg
  virtual_network_name         = azurerm_virtual_network.spoke.name
  remote_virtual_network_id    = azurerm_virtual_network.hub.id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
}

# ---------------------------------------------------------------------------
# Network security groups - explicit allow-list, everything else denied
# ---------------------------------------------------------------------------
resource "azurerm_network_security_group" "public" {
  name                = "nsg-${var.prefix}-public"
  location            = var.location
  resource_group_name = local.network_rg
  tags                = local.tags

  security_rule {
    name                       = "Allow-SSH-From-Admin"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = "${var.admin_ip}/32"
    destination_address_prefix = local.nva_private_ip
  }

  security_rule {
    name                       = "Allow-Egress-From-App-Subnet"
    description                = "Private subnet traffic routed to the NVA for SNAT to the internet"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = var.app_subnet_cidr
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "Deny-All-Inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_security_group" "web" {
  name                = "nsg-${var.prefix}-web"
  location            = var.location
  resource_group_name = local.network_rg
  tags                = local.tags

  security_rule {
    name                       = "Allow-HTTP-From-Internet"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = "Internet"
    destination_address_prefix = var.web_subnet_cidr
  }

  security_rule {
    name                       = "Allow-SSH-From-Jumpbox"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = "${local.nva_private_ip}/32"
    destination_address_prefix = var.web_subnet_cidr
  }

  security_rule {
    name                       = "Deny-All-Inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_security_group" "app" {
  name                = "nsg-${var.prefix}-app"
  location            = var.location
  resource_group_name = local.network_rg
  tags                = local.tags

  security_rule {
    name                       = "Allow-API-From-Web-Tier"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "8080"
    source_address_prefix      = var.web_subnet_cidr
    destination_address_prefix = var.app_subnet_cidr
  }

  security_rule {
    name                       = "Allow-SSH-From-Jumpbox"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = "${local.nva_private_ip}/32"
    destination_address_prefix = var.app_subnet_cidr
  }

  security_rule {
    name                       = "Deny-All-Inbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "public" {
  subnet_id                 = azurerm_subnet.hub_public.id
  network_security_group_id = azurerm_network_security_group.public.id
}

resource "azurerm_subnet_network_security_group_association" "web" {
  subnet_id                 = azurerm_subnet.web.id
  network_security_group_id = azurerm_network_security_group.web.id
}

resource "azurerm_subnet_network_security_group_association" "app" {
  subnet_id                 = azurerm_subnet.app.id
  network_security_group_id = azurerm_network_security_group.app.id
}

# ---------------------------------------------------------------------------
# Route table - force the private tier's internet egress through the hub NVA
# ---------------------------------------------------------------------------
resource "azurerm_route_table" "app" {
  name                          = "rt-${var.prefix}-app"
  location                      = var.location
  resource_group_name           = local.network_rg
  bgp_route_propagation_enabled = false
  tags                          = local.tags

  route {
    name                   = "default-via-hub-nva"
    address_prefix         = "0.0.0.0/0"
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = local.nva_private_ip
  }
}

resource "azurerm_subnet_route_table_association" "app" {
  subnet_id      = azurerm_subnet.app.id
  route_table_id = azurerm_route_table.app.id
}
