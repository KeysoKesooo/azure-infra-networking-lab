# Azure Cloud Infrastructure & Networking Lab

[![CI](https://github.com/KeysoKesooo/azure-infra-networking-lab/actions/workflows/ci.yml/badge.svg)](https://github.com/KeysoKesooo/azure-infra-networking-lab/actions/workflows/ci.yml)
![Azure](https://img.shields.io/badge/Microsoft%20Azure-0078D4?logo=microsoftazure&logoColor=white)
![Terraform](https://img.shields.io/badge/Terraform-844FBA?logo=terraform&logoColor=white)
![Ubuntu](https://img.shields.io/badge/Ubuntu%2024.04-E95420?logo=ubuntu&logoColor=white)
![Azure Monitor](https://img.shields.io/badge/Azure%20Monitor-0078D4?logo=microsoftazure&logoColor=white)

A secure, enterprise-style network topology on Microsoft Azure, built entirely with Terraform:

- **Hub-and-spoke VNets** with segmented **public and private subnets**
- Traffic hardened with **Network Security Groups**, a **route table** that forces private-subnet egress through an inspection VM, and **least-privilege RBAC**
- **Virtual machines** and a locked-down **storage account** accessed with a managed identity (no keys)
- **Governance and cost control**: resource-group boundaries, tags, Azure Policy, a delete lock, a tag-filtered budget and VM auto-shutdown
- **Azure Monitor**: diagnostic settings, the Azure Monitor Agent, a Log Analytics workspace and alert rules that email you

Everything deploys with one `terraform apply`. The guide below then walks through proving that each control works.

---

## Contents

- [Architecture](#architecture)
- [What the lab demonstrates](#what-the-lab-demonstrates)
- [Repository layout](#repository-layout)
- [Step-by-step deployment guide](#step-by-step-deployment-guide)
  - [Prerequisites](#prerequisites)
  - [Step 1. Install the tools and sign in](#step-1-install-the-tools-and-sign-in)
  - [Step 2. Create an SSH key](#step-2-create-an-ssh-key)
  - [Step 3. Configure the deployment](#step-3-configure-the-deployment)
  - [Step 4. Deploy](#step-4-deploy)
  - [Step 5. Confirm the alert email](#step-5-confirm-the-alert-email)
  - [Step 6. Test the traffic flow](#step-6-test-the-traffic-flow)
  - [Step 7. Prove the network hardening](#step-7-prove-the-network-hardening)
  - [Step 8. Check RBAC](#step-8-check-rbac)
  - [Step 9. Check governance and cost controls](#step-9-check-governance-and-cost-controls)
  - [Step 10. Explore Azure Monitor and trigger alerts](#step-10-explore-azure-monitor-and-trigger-alerts)
  - [Step 11. Clean up](#step-11-clean-up)
- [Building it by hand in the Azure Portal](#building-it-by-hand-in-the-azure-portal)
- [Troubleshooting](#troubleshooting)
- [Cost](#cost)
- [Roadmap](#roadmap)

---

## Architecture

```mermaid
flowchart LR
    admin([Your IP])
    internet((Internet))

    subgraph hub["Hub VNet · 10.10.0.0/16"]
        nva["vm-netlab-nva<br/>jumpbox + egress NVA<br/>snet-public · 10.10.1.4"]
    end

    subgraph spoke["Spoke VNet · 10.20.0.0/16"]
        web["vm-netlab-web<br/>nginx<br/>snet-web (public) · 10.20.1.4"]
        app["vm-netlab-app<br/>JSON API :8080<br/>snet-app (private) · 10.20.2.4"]
    end

    st[("Storage account<br/>firewall: default deny")]
    law[("Log Analytics<br/>+ alert rules")]
    mail([Email alerts])

    admin -- "SSH 22" --> nva
    internet -- "HTTP 80" --> web
    web -- "TCP 8080" --> app
    nva -- "SSH jump" --> web
    nva -- "SSH jump" --> app
    app -- "UDR 0.0.0.0/0" --> nva
    nva -- "SNAT egress" --> internet
    app -- "managed identity<br/>service endpoint" --> st
    hub -. "VNet peering" .- spoke
    nva -.-> law
    web -.-> law
    app -. "Azure Monitor Agent" .-> law
    law -. "action group" .-> mail
```

**Address plan**

| VNet | Subnet | CIDR | Tier | Hosts | Route table |
|------|--------|------|------|-------|-------------|
| `vnet-netlab-hub` 10.10.0.0/16 | `snet-public` | 10.10.1.0/24 | Public | `vm-netlab-nva` (public IP), the only SSH entry point and the egress NVA | System routes |
| `vnet-netlab-spoke` 10.20.0.0/16 | `snet-web` | 10.20.1.0/24 | Public | `vm-netlab-web` (public IP), nginx | System routes |
| | `snet-app` | 10.20.2.0/24 | **Private** | `vm-netlab-app` (no public IP, no default outbound access) | `rt-netlab-app`: 0.0.0.0/0 → 10.10.1.4 |

**Resource groups** (each one is a boundary for RBAC, policy, locks and cost reporting)

| Resource group | Contains | Guardrails |
|----------------|----------|------------|
| `rg-netlab-network` | VNets, subnets, peerings, NSGs, route table | **CanNotDelete lock**, Allowed-locations policy |
| `rg-netlab-workload` | VMs, NICs, public IPs, disks, storage account | Allowed-locations policy, secure-transfer audit policy, custom VM Operator role |
| `rg-netlab-monitoring` | Log Analytics, data collection rule, action group, alert rules | Allowed-locations policy |

**NSG rules.** Each subnet ends in an explicit `Deny-All-Inbound` (priority 4096), so only the listed flows are allowed:

| NSG | Priority | Rule | Source | Port |
|-----|---------:|------|--------|------|
| `nsg-netlab-public` | 100 | Allow-SSH-From-Admin | your IP /32 | 22 |
| | 110 | Allow-Egress-From-App-Subnet | 10.20.2.0/24 | any (traffic the NVA forwards) |
| `nsg-netlab-web` | 100 | Allow-HTTP-From-Internet | Internet | 80 |
| | 110 | Allow-SSH-From-Jumpbox | 10.10.1.4/32 | 22 |
| `nsg-netlab-app` | 100 | Allow-API-From-Web-Tier | 10.20.1.0/24 | 8080 |
| | 110 | Allow-SSH-From-Jumpbox | 10.10.1.4/32 | 22 |

## What the lab demonstrates

| Area | Implementation |
|------|----------------|
| **Custom VNets and segmented subnets** | Hub-and-spoke VNets with bidirectional peering (`allow_forwarded_traffic`). The public tiers have public IPs. The private app subnet has neither public IPs nor default outbound access ([network.tf](terraform/network.tf)) |
| **NSGs** | Per-subnet allow-lists ending in an explicit deny. SSH is only possible from your IP to the jumpbox, and from the jumpbox to the spokes. The API port is reachable only from the web subnet |
| **Route tables** | A user-defined route (UDR) sends all of the private subnet's internet traffic to a Linux NVA in the hub (IP forwarding + iptables SNAT, with `FORWARD` default-drop). Gateway route propagation is disabled ([nva.yaml.tftpl](terraform/cloud-init/nva.yaml.tftpl)) |
| **RBAC** | A custom **VM Operator** role (start, stop, restart and read only). The app VM's managed identity gets **Storage Blob Data Contributor on a single container**, with no account keys. Optional Entra ID group assignments ([rbac.tf](terraform/rbac.tf)) |
| **VMs** | Three Ubuntu 24.04 VMs configured by cloud-init: an NVA/jumpbox, nginx web tier, and Python API tier. They use system-assigned identities, managed boot diagnostics and nightly auto-shutdown ([compute.tf](terraform/compute.tf)) |
| **Managed storage** | StorageV2 with HTTPS and TLS 1.2 only and no public blobs. The firewall denies by default and allows only the private subnet's service endpoint and your IP. Versioning, soft delete, and a lifecycle policy (cool after 30 days, delete after 90) are enabled ([storage.tf](terraform/storage.tf)) |
| **Resource-group governance** | Three RGs by responsibility, consistent tags (`project`, `environment`, `owner`, `cost-center`, `managed-by`), an **Allowed locations** policy, a **secure transfer** audit policy, and a **CanNotDelete** lock ([governance.tf](terraform/governance.tf)) |
| **Cost management** | A monthly **budget filtered by the `project` tag** that emails at 80% forecast and 100% actual. VM auto-shutdown, a 1 GB/day Log Analytics cap, and storage lifecycle tiering also keep costs down |
| **Azure Monitor** | Diagnostic settings for NSGs, VNets and blob storage send logs and metrics to Log Analytics. The Azure Monitor Agent and a data collection rule collect perf counters and syslog. **Alerts** email you on CPU above 80%, low memory, more than 10 failed SSH logins in 15 minutes, and any NSG rule change ([monitoring.tf](terraform/monitoring.tf)) |

## Repository layout

```
.
├── terraform/
│   ├── versions.tf               # Terraform + azurerm/random providers
│   ├── variables.tf              # all inputs (region, CIDRs, admin IP, email, RBAC principals ...)
│   ├── main.tf                   # resource groups, tags, naming
│   ├── network.tf                # VNets, subnets, peering, NSGs, route table
│   ├── compute.tf                # NICs, public IPs, VMs, auto-shutdown
│   ├── storage.tf                # storage account, container, lifecycle policy
│   ├── rbac.tf                   # custom role + role assignments
│   ├── governance.tf             # Azure Policy, resource lock, budget
│   ├── monitoring.tf             # Log Analytics, diagnostic settings, AMA + DCR, alerts
│   ├── outputs.tf                # URLs, SSH commands, names
│   ├── terraform.tfvars.example
│   └── cloud-init/               # first-boot config for the nva, web and app VMs
├── monitoring/queries.kql        # ready-made Log Analytics queries
├── scripts/verify-lab.sh         # one-shot post-deployment checks
├── docs/PORTAL-GUIDE.md          # build the same lab by hand in the Azure Portal
└── .github/workflows/ci.yml      # terraform validate + shellcheck
```

---

## Step-by-step deployment guide

### Prerequisites

- An **Azure subscription** where you have **Owner** rights (needed for role assignments, policy assignments and locks).
  A free trial or pay-as-you-go subscription works.
- At least **3 vCPUs** of regional quota for B-series VMs (a fresh free trial has enough)
- A terminal with **bash** (Linux, macOS, WSL, or Git Bash on Windows)

### Step 1. Install the tools and sign in

1. Install the [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) and
   [Terraform ≥ 1.5](https://developer.hashicorp.com/terraform/install).
2. Sign in and select the subscription to use:

   ```bash
   az login
   az account list -o table
   az account set --subscription "<subscription name or id>"
   az account show --query "{name:name, id:id}" -o table
   ```

3. Clone the repository:

   ```bash
   git clone https://github.com/KeysoKesooo/azure-infra-networking-lab.git
   cd azure-infra-networking-lab
   ```

### Step 2. Create an SSH key

Skip this if you already have `~/.ssh/id_rsa.pub`.

```bash
ssh-keygen -t rsa -b 4096 -f ~/.ssh/id_rsa -C "azure-netlab"
```

The VMs accept key-based SSH only. Password authentication is disabled.

### Step 3. Configure the deployment

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
curl -s https://api.ipify.org; echo        # your public IP for admin_ip
```

Edit `terraform.tfvars`:

| Variable | What to set |
|----------|-------------|
| `subscription_id` | Output of `az account show --query id -o tsv` |
| `location` | A region near you, e.g. `southeastasia` |
| `admin_ip` | Your public IP from the command above (**no** `/32`) |
| `alert_email` | Where alerts and budget notifications go |
| `monthly_budget` | Budget amount for the lab (set `0` to skip) |
| `*_principal_ids` | Optional: object IDs of Entra ID users or groups for RBAC (see [Step 8](#step-8-check-rbac)) |

### Step 4. Deploy

```bash
terraform init
terraform plan -out tfplan        # review: ~60 resources
terraform apply tfplan
```

The deployment takes about 10–15 minutes. Most of that time goes to the VMs and the Azure Monitor Agent extensions.
When it finishes:

```bash
terraform output
```

The output includes `web_url`, `jumpbox_public_ip`, the `ssh_commands`, the storage account name and the
Log Analytics workspace ID. The VMs keep configuring themselves with cloud-init for another
2–3 minutes after Terraform finishes.

Optionally, run every check from steps 6–9 at once:

```bash
cd ..
./scripts/verify-lab.sh
```

### Step 5. Confirm the alert email

Azure sends an *"You've been added to an Azure Monitor action group"* email to `alert_email`.
No click is needed, but check that it arrived (look in spam too). It confirms that alert notifications can reach you.

### Step 6. Test the traffic flow

1. **Internet → web tier → private app tier.** Open `web_url` in a browser, or:

   ```bash
   curl -s "$(terraform -chdir=terraform output -raw web_url)/api/"
   ```

   Expected JSON:

   ```json
   {
     "tier": "app (private subnet)",
     "hostname": "netlab-app",
     "requestFrom": "10.20.1.4",
     "egressPublicIp": "<same as jumpbox_public_ip>",
     "lastBlobHeartbeat": { "host": "netlab-app", "time": "...", "auth": "managed-identity" },
     "time": "..."
   }
   ```

   - `requestFrom` = `10.20.1.4` shows the request came through the web tier.
   - `egressPublicIp` equals the jumpbox IP, which proves the **route table forces the private subnet's
     internet traffic through the hub NVA**.
   - `lastBlobHeartbeat` shows the VM wrote to storage with its **managed identity** (it appears about 2 minutes after boot).

2. **SSH through the jumpbox.** It is the only SSH entry point:

   ```bash
   terraform -chdir=terraform output ssh_commands
   ssh azureuser@<jumpbox_public_ip>                          # hub jumpbox
   ssh -J azureuser@<jumpbox_public_ip> azureuser@10.20.2.4   # private app VM via ProxyJump
   ```

   On the app VM:

   ```bash
   curl -s https://api.ipify.org; echo        # prints the jumpbox/NVA public IP
   systemctl status netlab-app netlab-heartbeat.timer --no-pager
   sudo /opt/netlab/heartbeat.sh              # write a heartbeat blob on demand
   ```

### Step 7. Prove the network hardening

| Test | How | Expected |
|------|-----|----------|
| Web VM SSH from the internet | `ssh -o ConnectTimeout=5 azureuser@<web public IP>` | **Times out**. SSH is allowed only from the jumpbox |
| API from the wrong subnet | On the jumpbox: `curl -m 5 http://10.20.2.4:8080` | **Times out**. Port 8080 is open only to `snet-web` |
| API from the web tier | On the web VM: `curl -s http://10.20.2.4:8080` | JSON response |
| App VM has no public IP | `az vm list-ip-addresses -g rg-netlab-workload -o table` | No public IP on `vm-netlab-app` |
| Forced egress route | `az network nic show-effective-route-table -g rg-netlab-workload -n nic-netlab-app -o table` | `0.0.0.0/0` → **VirtualAppliance 10.10.1.4** (User source) |
| Storage firewall | On the web VM: `curl -s -o /dev/null -w '%{http_code}\n' "https://<storage>.blob.core.windows.net/heartbeats?restype=container&comp=list"` | **403**. Only `snet-app` and your IP are allowed |
| NVA only forwards the private subnet | On the jumpbox: `sudo iptables -S FORWARD` and `sudo iptables -t nat -S POSTROUTING` | `FORWARD` policy DROP; ACCEPT/MASQUERADE for 10.20.2.0/24 only |

You can also use **Network Watcher → IP flow verify** in the portal. Pick `vm-netlab-app`, inbound TCP 8080, and
remote IP `10.10.1.4`, and it names the NSG rule that denies the flow.

### Step 8. Check RBAC

1. **Managed identity, least privilege.** The app VM can write blobs to one container and nothing else:

   ```bash
   az role assignment list --assignee "$(terraform -chdir=terraform output -raw app_vm_principal_id)" --all -o table
   # Role: Storage Blob Data Contributor   Scope: .../storageAccounts/<name>/blobServices/default/containers/heartbeats
   ```

2. **Custom role.** View the VM Operator definition:

   ```bash
   az role definition list --custom-role-only true --query "[?contains(roleName, 'VM Operator')].{name:roleName, actions:permissions[0].actions}" -o json
   ```

3. **Assign roles to people (optional):**
   1. In **Microsoft Entra ID → Groups → New group**, create security groups such as `Lab Network Admins`,
      `Lab VM Operators` and `Lab Readers`, and add members.
   2. Copy each group's **Object ID** into `network_admin_principal_ids`, `vm_operator_principal_ids` or
      `reader_principal_ids` in `terraform.tfvars`, then run `terraform apply`.
   3. Sign in as a VM Operator. You can start, stop and restart the VMs, but **Delete**, **Size** and networking
      changes are blocked.

### Step 9. Check governance and cost controls

| Control | How to check | Expected |
|---------|--------------|----------|
| Tags | `az group list --tag project=netlab -o table` | All three resource groups, each tagged `project`, `environment`, `owner`, `cost-center`, `managed-by` |
| Allowed locations | `az network nsg create -g rg-netlab-workload -n policy-test -l eastus` (pick a region other than yours) | **RequestDisallowedByPolicy** |
| Delete lock | `az network vnet delete -g rg-netlab-network -n vnet-netlab-hub` | **ScopeLocked**, and nothing is deleted |
| Policy compliance | Portal → **Policy → Compliance** | Assignments listed for the lab RGs. The storage account is compliant with secure transfer |
| Budget | Portal → **Cost Management → Budgets** → `budget-netlab` | Monthly budget filtered on `project = netlab` with 80% and 100% alerts |
| Cost by tag | Portal → **Cost Management → Cost analysis** → *Group by: Tag → project* | Lab spend appears under `netlab` (cost data lags about 24 h) |
| Auto-shutdown | Portal → each VM → **Operations → Auto-shutdown** | Enabled daily at 19:00 |

### Step 10. Explore Azure Monitor and trigger alerts

1. **Logs.** Open the Log Analytics workspace (`rg-netlab-monitoring`) → **Logs**, and run the queries in
   [`monitoring/queries.kql`](monitoring/queries.kql) (agent heartbeats, CPU and memory charts, failed SSH logins,
   NSG rule hit counters, and the storage access audit showing `AuthenticationType = OAuth`). From the CLI:

   ```bash
   az monitor log-analytics query -w "$(terraform -chdir=terraform output -raw log_analytics_workspace_id)" \
     --analytics-query "Heartbeat | summarize LastSeen = max(TimeGenerated) by Computer" -o table
   ```

2. **Metrics.** Open a VM → **Monitoring → Metrics**, then chart *Percentage CPU* and *Available Memory Bytes*.
3. **Trigger the alerts.** An email arrives within about 5–15 minutes of each:

   | Alert | Trigger |
   |-------|---------|
   | CPU > 80% | On the web VM: `timeout 900 yes > /dev/null &` |
   | NSG rule changed | Portal → `nsg-netlab-web` → add any inbound rule, then delete it (or run `terraform apply` to revert the drift) |
   | Failed SSH logins | From your machine: `for i in $(seq 1 12); do ssh -o BatchMode=yes -o ConnectTimeout=5 nobody@<jumpbox_public_ip> true; done` |

4. **Alert history.** Portal → **Monitor → Alerts** lists every fired alert and its state.

### Step 11. Clean up

```bash
cd terraform
terraform destroy
```

Terraform removes the delete lock first, then everything else. Confirm in the portal that the three
`rg-netlab-*` resource groups are gone.

---

## Building it by hand in the Azure Portal

To learn the click-path, or to show you can do it without IaC, follow
**[docs/PORTAL-GUIDE.md](docs/PORTAL-GUIDE.md)**. It builds the same lab manually, step by step, with the exact
settings for every resource. Then come back to [Step 6](#step-6-test-the-traffic-flow) to verify it.

## Troubleshooting

| Symptom | Cause / fix |
|---------|-------------|
| `terraform apply` fails on the storage account with **403** | Your public IP changed. Update `admin_ip` and re-apply. Run Terraform from the machine whose IP is `admin_ip`, not Cloud Shell |
| The web page says *App tier unreachable* | cloud-init is still running. Wait 2–3 minutes, or on the app VM run `cloud-init status --wait` and `systemctl status netlab-app` |
| `egressPublicIp` shows *unavailable*, or the AMA extension on the app VM is slow to install | The NVA is not forwarding. On the jumpbox, check `systemctl status nva-nat` and `sudo iptables -t nat -S`, and check the app NIC's effective routes |
| No heartbeat blobs | Role assignments can take about 10 minutes to propagate. Run `sudo /opt/netlab/heartbeat.sh` on the app VM: *AuthorizationPermissionMismatch* means RBAC, *AuthorizationFailure* means the storage firewall |
| **SkuNotAvailable** / quota errors for VMs | Try another `vm_size` (e.g. `Standard_B2s`) or region, or request more vCPU quota |
| Budget creation fails | Some subscription types (e.g. certain sponsorship or student offers) don't support budgets. Set `monthly_budget = 0` |
| *RequestDisallowedByPolicy* when adding resources by hand | Working as intended. Create them in the lab region |
| Manual delete fails with *ScopeLocked* | Working as intended. Remove the lock first (`az lock delete`), or use `terraform destroy` |

## Cost

Approximate pay-as-you-go prices (they vary by region):

| Item | Cost |
|------|------|
| 3 × Standard_B1ms VMs | about $0.02–0.025/hour each while running. Auto-shutdown stops them at 19:00 |
| 2 × Standard static public IPs | about $0.005/hour each, **billed even when VMs are stopped** |
| 3 × 30 GiB Standard SSD OS disks | about $2–3/month each |
| Log Analytics | pay-per-GB ingestion, **capped at 1 GB/day** |
| Storage account | cents |

Expect roughly **$0.08–0.10/hour** while running, or about **$1–2/day** with the nightly shutdown.
Azure free-trial credit covers it easily. **Run `terraform destroy` when you're done.**

## Roadmap

- Azure Bastion instead of a public jumpbox
- Azure Firewall (or a NAT Gateway) in place of the Linux NVA
- Private Endpoint and a Private DNS zone for storage instead of a service endpoint
- VNet flow logs with Traffic Analytics
- Remote Terraform state in an Azure Storage backend with state locking
- A policy initiative (required tags, deny public IPs in private subnets) at management-group scope
- Microsoft Entra ID login for the VMs instead of SSH keys
