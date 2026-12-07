# Building the lab by hand in the Azure Portal

This guide builds the same environment that Terraform deploys, one click-path at a time. Follow it to learn
how the pieces fit together, then verify the result with **steps 6–10 of the [README](../README.md#step-6-test-the-traffic-flow)**.

> Portal labels change occasionally. If a field isn't exactly where described, search for its name on the blade.
> All names below assume the prefix `netlab` and region **Southeast Asia**. Use one region for everything.

**Tags to add on every resource** (the *Tags* tab of each create wizard):

| Name | Value |
|------|-------|
| `project` | `netlab` |
| `environment` | `lab` |
| `owner` | `cloud-team` |
| `cost-center` | `it-lab` |
| `managed-by` | `portal` |

---

## 1. Resource groups

**Resource groups → Create**, three times:

| Name | Purpose |
|------|---------|
| `rg-netlab-network` | VNets, subnets, NSGs, route table |
| `rg-netlab-workload` | VMs, NICs, public IPs, storage |
| `rg-netlab-monitoring` | Log Analytics, alerts |

## 2. Virtual networks and subnets

**Virtual networks → Create** (resource group `rg-netlab-network`):

| VNet | Address space | Subnets |
|------|---------------|---------|
| `vnet-netlab-hub` | 10.10.0.0/16 | `snet-public` 10.10.1.0/24 |
| `vnet-netlab-spoke` | 10.20.0.0/16 | `snet-web` 10.20.1.0/24, `snet-app` 10.20.2.0/24 |

For `snet-app` (edit the subnet after creation):

- **Private subnet**: enable (disables default outbound access)
- **Service endpoints**: add `Microsoft.Storage`

## 3. Network security groups

**Network security groups → Create** three NSGs in `rg-netlab-network`, then add these **inbound** rules
(Settings → Inbound security rules → Add):

**`nsg-netlab-public`**

| Priority | Name | Source | Source IPs | Dest. | Service / port | Protocol | Action |
|---------:|------|--------|------------|-------|----------------|----------|--------|
| 100 | Allow-SSH-From-Admin | IP addresses | *your IP*/32 | 10.10.1.4 | 22 | TCP | Allow |
| 110 | Allow-Egress-From-App-Subnet | IP addresses | 10.20.2.0/24 | Any | * | Any | Allow |
| 4096 | Deny-All-Inbound | Any | | Any | * | Any | Deny |

**`nsg-netlab-web`**

| Priority | Name | Source | Dest. | Port | Protocol | Action |
|---------:|------|--------|-------|------|----------|--------|
| 100 | Allow-HTTP-From-Internet | Service Tag `Internet` | 10.20.1.0/24 | 80 | TCP | Allow |
| 110 | Allow-SSH-From-Jumpbox | 10.10.1.4/32 | 10.20.1.0/24 | 22 | TCP | Allow |
| 4096 | Deny-All-Inbound | Any | Any | * | Any | Deny |

**`nsg-netlab-app`**

| Priority | Name | Source | Dest. | Port | Protocol | Action |
|---------:|------|--------|-------|------|----------|--------|
| 100 | Allow-API-From-Web-Tier | 10.20.1.0/24 | 10.20.2.0/24 | 8080 | TCP | Allow |
| 110 | Allow-SSH-From-Jumpbox | 10.10.1.4/32 | 10.20.2.0/24 | 22 | TCP | Allow |
| 4096 | Deny-All-Inbound | Any | Any | * | Any | Deny |

Associate each NSG with its subnet: **NSG → Settings → Subnets → Associate**
(`nsg-netlab-public` → `snet-public`, `nsg-netlab-web` → `snet-web`, `nsg-netlab-app` → `snet-app`).

## 4. VNet peering

**`vnet-netlab-hub` → Settings → Peerings → Add**. One wizard creates both directions:

| Setting | This VNet (hub → spoke) | Remote VNet (spoke → hub) |
|---------|-------------------------|---------------------------|
| Peering link name | `peer-hub-to-spoke` | `peer-spoke-to-hub` |
| Allow access to the peered VNet | ✔ | ✔ |
| Allow forwarded traffic | ✔ | ✔ |
| Gateway transit | ✘ | ✘ |

Both sides must show **Connected**.

## 5. Storage account

**Storage accounts → Create** in `rg-netlab-workload`:

| Tab | Setting | Value |
|-----|---------|-------|
| Basics | Name | `stnetlab<random>` (globally unique, lowercase) |
| | Performance / Redundancy | Standard / LRS |
| Advanced | Require secure transfer | ✔ |
| | Minimum TLS version | 1.2 |
| | Allow enabling anonymous access on containers | ✘ |
| Networking | Public network access | **Enabled from selected virtual networks and IP addresses** |
| | Virtual networks | `vnet-netlab-spoke` / `snet-app` |
| | Address range | *your public IP* |
| | Exceptions | Allow trusted Azure services |
| Data protection | Soft delete for blobs / containers | ✔ 7 days |
| | Versioning for blobs | ✔ |

After creation:

1. **Data storage → Containers → + Container**, name `heartbeats`, access level **Private**.
2. **Data management → Lifecycle management → Add a rule** `tier-and-expire-heartbeats`, limited to blob prefix
   `heartbeats/`. Base blobs: move to cool after 30 days and delete after 90. Versions: delete after 7 days.

## 6. Log Analytics workspace

**Log Analytics workspaces → Create** in `rg-netlab-monitoring`, name `log-netlab`. Afterwards set
**Usage and estimated costs → Daily cap** to 1 GB, and **Data retention** to 30 days.

## 7. Virtual machines

Create three VMs in `rg-netlab-workload` (**Virtual machines → Create → Azure virtual machine**):

| Setting | `vm-netlab-nva` | `vm-netlab-web` | `vm-netlab-app` |
|---------|-----------------|-----------------|-----------------|
| Image | Ubuntu Server 24.04 LTS | same | same |
| Size | Standard_B1ms | same | same |
| Authentication | SSH public key, user `azureuser` | same | same |
| Public inbound ports | None | None | None |
| VNet / subnet | hub / `snet-public` | spoke / `snet-web` | spoke / `snet-app` |
| Public IP | new, Standard | new, Standard | **None** |
| NIC network security group | **None** (the subnet NSG applies) | None | None |
| Management → System-assigned managed identity | ✔ | ✔ | ✔ |
| Management → Auto-shutdown | 19:00 | 19:00 | 19:00 |
| Monitoring → Boot diagnostics | Managed storage account | same | same |
| Advanced → Custom data | `nva.yaml.tftpl`* | `web.yaml.tftpl`* | `app.yaml.tftpl`* |

\* Paste the matching file from [`terraform/cloud-init/`](../terraform/cloud-init/) and replace the placeholders first:

| File | Placeholder | Replace with |
|------|-------------|--------------|
| `nva.yaml.tftpl` | `${private_subnet_cidr}` | `10.20.2.0/24` |
| `web.yaml.tftpl` | `${app_private_ip}` | `10.20.2.4` |
| `app.yaml.tftpl` | `${storage_account}` / `${container}` | your storage account name / `heartbeats` |

After each VM is created, open its **NIC → IP configurations → ipconfig1** and set the private IP to **Static**:
`10.10.1.4` (nva), `10.20.1.4` (web), `10.20.2.4` (app).
On the **NVA's NIC** only, also tick **Enable IP forwarding** and save.

## 8. Route table

**Route tables → Create** `rt-netlab-app` in `rg-netlab-network`, with **Propagate gateway routes = No**. Then:

1. **Routes → Add**: name `default-via-hub-nva`, destination `0.0.0.0/0`, next hop type **Virtual appliance**,
   next hop address `10.10.1.4`.
2. **Subnets → Associate**: `vnet-netlab-spoke` / `snet-app`.

Check it: **vm-netlab-app → Networking → NIC → Help → Effective routes** shows `0.0.0.0/0 → 10.10.1.4`.

## 9. RBAC

1. **Managed identity → storage:** open the storage account → **Containers → heartbeats → Access Control (IAM) →
   Add role assignment**. Choose **Storage Blob Data Contributor**, assign access to **Managed identity**,
   and select `vm-netlab-app`. Scoping it to the container, not the account, is least privilege.
2. **Custom role:** open `rg-netlab-workload` → **Access control (IAM) → Add → Add custom role → Start from JSON**
   and upload:

   ```json
   {
     "properties": {
       "roleName": "netlab VM Operator",
       "description": "Start, stop, restart and view the lab VMs - no create, modify or delete.",
       "assignableScopes": ["/subscriptions/<subscription-id>/resourceGroups/rg-netlab-workload"],
       "permissions": [{
         "actions": [
           "Microsoft.Compute/virtualMachines/read",
           "Microsoft.Compute/virtualMachines/instanceView/read",
           "Microsoft.Compute/virtualMachines/start/action",
           "Microsoft.Compute/virtualMachines/restart/action",
           "Microsoft.Compute/virtualMachines/powerOff/action",
           "Microsoft.Compute/virtualMachines/deallocate/action",
           "Microsoft.Network/networkInterfaces/read",
           "Microsoft.Network/publicIPAddresses/read",
           "Microsoft.Resources/subscriptions/resourceGroups/read",
           "Microsoft.Insights/metrics/read"
         ],
         "notActions": []
       }]
     }
   }
   ```

3. **Groups (optional):** in **Microsoft Entra ID → Groups**, create `Lab Network Admins`, `Lab VM Operators` and
   `Lab Readers`. Assign **Network Contributor** on `rg-netlab-network`, **netlab VM Operator** on
   `rg-netlab-workload`, and **Reader** on all three resource groups.

## 10. Governance and cost

1. **Policy:** **Policy → Assignments → Assign policy**
   - *Allowed locations*: scope each `rg-netlab-*` group, and allow only your lab region.
   - *Secure transfer to storage accounts should be enabled*: scope `rg-netlab-workload`, effect **Audit**.
2. **Lock:** `rg-netlab-network` → **Settings → Locks → Add**, name `lock-netlab-network-cannotdelete`,
   type **Delete**.
3. **Budget:** **Cost Management → Budgets → Add** (scope: your subscription)
   - Name `budget-netlab`, reset period Monthly, amount e.g. 20
   - **Filter**: Tag `project` = `netlab`
   - Alerts: 80% **Forecasted** and 100% **Actual**, sent to your email

## 11. Azure Monitor

1. **Diagnostic settings** (send to `log-netlab`, all log categories and metrics): each NSG, both VNets, and the
   storage account's **blob** service (*storage account → Monitoring → Diagnostic settings → blob*).
2. **Data collection rule:** **Monitor → Data Collection Rules → Create** `dcr-netlab-linux` in
   `rg-netlab-monitoring`, platform **Linux**.
   - *Resources*: add the three VMs. This also installs the **Azure Monitor Agent**.
   - *Collect and deliver*: **Performance counters** (CPU, memory, disk, network) and **Linux syslog** (`auth`,
     `authpriv`, `daemon`, `syslog`, `user` at level *Info* and above), with destination `log-netlab`.
3. **Action group:** **Monitor → Alerts → Action groups → Create** `ag-netlab-ops`, with an email notification to you.
4. **Alert rules** (**Monitor → Alerts → Create → Alert rule**), each wired to `ag-netlab-ops`:

   | Rule | Scope | Condition |
   |------|-------|-----------|
   | `alert-netlab-vm-cpu-high` | the 3 VMs | Metric *Percentage CPU*, average > 80, window 5 min |
   | `alert-netlab-vm-memory-low` | the 3 VMs | Metric *Available Memory Bytes*, average < 157286400 |
   | `alert-netlab-ssh-failed-logins` | `log-netlab` | Custom log search (below), count > 10, window 15 min, every 5 min |
   | `alert-netlab-nsg-rule-changed` | `rg-netlab-network` | Activity log: *Create or Update Security Rule* and *Delete Security Rule* |

   Log search query for the SSH rule:

   ```kusto
   Syslog
   | where Facility in ("auth", "authpriv")
   | where SyslogMessage has_any ("Failed password", "Invalid user", "authentication failure")
   ```

## 12. Verify and clean up

- Verify everything with **steps 6–10 of the [README](../README.md#step-6-test-the-traffic-flow)**.
- To clean up, delete the lock on `rg-netlab-network`, then delete the three resource groups and the budget.
