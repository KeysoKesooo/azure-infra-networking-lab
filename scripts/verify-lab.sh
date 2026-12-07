#!/usr/bin/env bash
# Post-deployment checks for the lab. Run from the repo root after `terraform apply`:
#   ./scripts/verify-lab.sh
# Needs: Azure CLI (logged in), Terraform, curl.
set -uo pipefail

TF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../terraform" && pwd)"
tf() { terraform -chdir="$TF_DIR" output -raw "$1"; }

NET_RG=$(tf network_resource_group)
WL_RG=$(tf workload_resource_group)
WEB_URL=$(tf web_url)
NVA_IP=$(tf jumpbox_public_ip)
APP_NIC=$(tf app_nic_name)
APP_MI=$(tf app_vm_principal_id)
STORAGE=$(tf storage_account_name)

section() { printf '\n\033[1;36m== %s ==\033[0m\n' "$*"; }

section "1. Internet -> web tier -> private app tier"
curl -fsS --max-time 10 "$WEB_URL/api/" || echo "!! web/app tier not reachable yet (cloud-init may still be running)"

section "2. Private subnet egress goes through the hub NVA (expect $NVA_IP)"
curl -fsS --max-time 10 "$WEB_URL/api/" | grep -o '"egressPublicIp": *"[^"]*"' || true

section "3. Effective routes on the app NIC (expect 0.0.0.0/0 -> VirtualAppliance)"
az network nic show-effective-route-table -g "$WL_RG" -n "$APP_NIC" -o table

section "4. NSG rules"
for nsg in $(az network nsg list -g "$NET_RG" --query "[].name" -o tsv); do
  echo "-- $nsg"
  az network nsg rule list -g "$NET_RG" --nsg-name "$nsg" \
    --query "sort_by([], &priority)[].{Priority:priority, Name:name, Access:access, Proto:protocol, Port:destinationPortRange, Source:sourceAddressPrefix}" \
    -o table
done

section "5. RBAC - the app VM identity is scoped to a single blob container"
az role assignment list --assignee "$APP_MI" --all --query "[].{Role:roleDefinitionName, Scope:scope}" -o table

section "6. Governance - tagged resource groups, policy assignments, delete lock"
az group list --tag "project=$(az group show -n "$NET_RG" --query tags.project -o tsv)" --query "[].{Name:name, Tags:tags}" -o json
az policy assignment list -g "$NET_RG" --query "[].{Name:name, Display:displayName}" -o table
az lock list -g "$NET_RG" --query "[].{Name:name, Level:level}" -o table

section "7. Heartbeat blobs written by the managed identity"
az storage blob list --account-name "$STORAGE" -c heartbeats --auth-mode key \
  --query "[].{Blob:name, Modified:properties.lastModified}" -o table 2>/dev/null ||
  echo "!! could not list blobs - is admin_ip still your current public IP?"

section "Done"
