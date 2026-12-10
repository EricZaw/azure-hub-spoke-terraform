# Azure Hub-Spoke Network with Firewall and Segmentation (Terraform)

[![CI](https://github.com/zawmyothet/azure-hub-spoke-terraform/actions/workflows/ci.yml/badge.svg)](https://github.com/zawmyothet/azure-hub-spoke-terraform/actions/workflows/ci.yml)

A secure Azure landing-zone network built with Terraform: a central **hub** with **Azure Firewall**, and **prod / nonprod spokes** split into web, app and db tiers. All traffic between spokes and to the internet is forced through the firewall; traffic between tiers is controlled by NSGs. Every change is checked by CI (format, validate, lint, security scan) and by a custom **policy-as-code** test that fails the build if segmentation is broken.

It is built the way a regulated enterprise (for example a bank) would expect a network change to be built: default-deny, least privilege, central inspection, full logging, and automated checks before anything reaches production.

## Architecture

```mermaid
flowchart TB
    internet((Internet))

    subgraph HUB["Hub VNet 10.0.0.0/16"]
        FW["Azure Firewall<br/>+ Firewall Policy<br/>AzureFirewallSubnet 10.0.0.0/26"]
        MGMT["snet-mgmt 10.0.3.0/24<br/>(jump hosts)"]
        GW["GatewaySubnet 10.0.1.0/27<br/>(reserved: ExpressRoute / VPN)"]
        LAW[("Log Analytics<br/>firewall logs")]
    end

    subgraph PROD["Spoke: prod 10.1.0.0/16"]
        PW["web 10.1.1.0/24"] -->|8443| PA["app 10.1.2.0/24"] -->|1433 / 5432| PD["db 10.1.3.0/24"]
    end

    subgraph NONPROD["Spoke: nonprod 10.2.0.0/16"]
        NW["web 10.2.1.0/24"] -->|8443| NA["app 10.2.2.0/24"] -->|1433 / 5432| ND["db 10.2.3.0/24"]
    end

    PROD <-->|peering, UDR 0.0.0.0/0 → FW| FW
    NONPROD <-->|peering, UDR 0.0.0.0/0 → FW| FW
    MGMT -->|SSH via FW| FW
    FW -->|FQDN allow-list only| internet
    FW -.-> LAW
    NONPROD -.-x|denied by firewall| PROD
```

## What it enforces

| Flow | Result | Enforced by |
|---|---|---|
| prod web → prod app (8443) | ✅ Allowed | NSG on app subnet |
| prod app → prod db (1433/5432) | ✅ Allowed | NSG on db subnet |
| prod web → prod db | ❌ Denied | NSG default-deny (no tier skipping) |
| nonprod → prod (anything) | ❌ Denied and logged | Firewall: explicit Deny collection |
| hub mgmt → any spoke (SSH 22) | ✅ Allowed, inspected | Firewall + NSG |
| spokes → internet, approved FQDNs (HTTPS) | ✅ Allowed | Firewall application rule (allow-list) |
| spokes → any other internet site | ❌ Denied | Firewall default-deny |
| internet → spokes | ❌ No path | No public IPs or DNAT on workloads |

## Key design decisions

- **Hub-spoke with no spoke-to-spoke peering.** Spokes can only reach each other through the hub firewall, so every cross-environment flow is inspected and logged.
- **Forced routing (UDR).** Each spoke route table sends `0.0.0.0/0` to the firewall and has BGP propagation disabled, so a learned route cannot bypass inspection.
- **Symmetric management path.** The peered hub range is a more specific system route than `0.0.0.0/0`, so management traffic would otherwise skip the firewall on the way back. Both sides route the management subnet via the firewall to keep the path symmetric.
- **Two layers of segmentation.** The firewall controls traffic *between* zones (macro-segmentation); NSGs control traffic *between tiers inside* a zone (micro-segmentation). Each NSG ends with an explicit deny-all, which overrides Azure's built-in "allow VirtualNetwork" rule.
- **Egress allow-list.** Workloads reach the internet only for approved FQDNs over HTTPS (patching, package repositories), which reduces data-exfiltration and malware call-back risk.
- **Central logging.** All firewall logs go to Log Analytics (resource-specific tables) for investigation and audit evidence.
- **Room to grow.** `GatewaySubnet` is reserved for ExpressRoute/VPN to on-premises; the firewall tier is a variable (Basic for the lab, Standard/Premium for production with threat-intel deny and IDPS).

## Repository layout

```
.
├── main.tf                  # Resource groups, Log Analytics, hub + spokes, tier rules
├── firewall_policy.tf       # Firewall policy: deny, management, egress allow-list
├── variables.tf / outputs.tf / versions.tf
├── terraform.tfvars.example
├── modules/
│   ├── hub/                 # Hub VNet, firewall, subnets, mgmt routing, diagnostics
│   ├── spoke/               # Spoke VNet, tier subnets, NSGs, route table, peering
│   └── test-vm/             # Optional small VMs to prove the rules
├── scripts/validate_segmentation.py   # Policy-as-code check on the Terraform plan
├── tests/                   # Unit tests for the policy check
└── .github/workflows/ci.yml # fmt, validate, tflint, checkov, pytest
```

## Automated checks (CI)

Every push and pull request runs:

1. `terraform fmt -check` and `terraform validate`
2. **tflint** with the Azure ruleset (invalid SKUs, VM sizes and other Azure values)
3. **checkov** security scan (88 checks pass; 5 documented skips that don't apply to this lab, each with a reason in the code)
4. **pytest** on the segmentation policy check

Before applying, the same policy check runs against the real plan:

```bash
terraform plan -out tfplan
terraform show -json tfplan > plan.json
python scripts/validate_segmentation.py plan.json
```

It fails if any spoke subnet is missing an NSG or route table, if the default route does not point at the firewall, if any NSG allows all ports from anywhere, if a spoke peers with another spoke, or if the firewall policy has no deny rules.

## Deploy

> ⚠️ **Cost:** Azure Firewall is billed per hour while it exists (Basic is the cheapest tier). Deploy, test, take your screenshots, then run `terraform destroy` the same day. Check current prices on the Azure pricing page.

Prerequisites: Azure subscription, [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli), Terraform ≥ 1.6, Python 3.

```bash
git clone https://github.com/zawmyothet/azure-hub-spoke-terraform.git
cd azure-hub-spoke-terraform

az login
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)

cp terraform.tfvars.example terraform.tfvars   # optional: set deploy_test_vms = true and your SSH key
terraform init
terraform plan -out tfplan
terraform show -json tfplan > plan.json
python scripts/validate_segmentation.py plan.json
terraform apply tfplan                          # about 10-15 minutes, mostly the firewall
```

Tear down:

```bash
terraform destroy
```

## Test the segmentation

With `deploy_test_vms = true`, one small Ubuntu VM (no public IP) is created in each tier. Tests run through Azure Run Command, so no inbound access is needed.

```bash
RG_PROD=rg-hubspoke-spoke-prod
RG_NONPROD=rg-hubspoke-spoke-nonprod
terraform output test_vm_private_ips              # note the prod-app IP

# 1. Start a listener on prod-app (port 8443) and prod-db (port 1433)
az vm run-command invoke -g $RG_PROD -n vm-hubspoke-prod-app --command-id RunShellScript \
  --scripts "systemd-run --unit=l8443 nc -lk 8443"
az vm run-command invoke -g $RG_PROD -n vm-hubspoke-prod-db --command-id RunShellScript \
  --scripts "systemd-run --unit=l1433 nc -lk 1433"

# 2. prod-web -> prod-app:8443   expected: succeeded
az vm run-command invoke -g $RG_PROD -n vm-hubspoke-prod-web --command-id RunShellScript \
  --scripts "nc -zvw3 <prod-app-ip> 8443"

# 3. prod-web -> prod-db:1433    expected: timed out (NSG: no tier skipping)
az vm run-command invoke -g $RG_PROD -n vm-hubspoke-prod-web --command-id RunShellScript \
  --scripts "nc -zvw3 <prod-db-ip> 1433"

# 4. nonprod-app -> prod-app:8443  expected: timed out (firewall deny, logged)
az vm run-command invoke -g $RG_NONPROD -n vm-hubspoke-nonprod-app --command-id RunShellScript \
  --scripts "nc -zvw3 <prod-app-ip> 8443"

# 5. Egress allow-list: github.com allowed, example.com blocked
az vm run-command invoke -g $RG_PROD -n vm-hubspoke-prod-app --command-id RunShellScript \
  --scripts "curl -sI -m 5 https://github.com | head -1; curl -sI -m 5 https://example.com || echo BLOCKED"
```

See the denied flows in Log Analytics (logs can take a few minutes to arrive):

```kusto
AZFWNetworkRule
| where Action == "Deny"
| project TimeGenerated, SourceIp, DestinationIp, DestinationPort, RuleCollection, Rule
| order by TimeGenerated desc

AZFWApplicationRule
| project TimeGenerated, SourceIp, Fqdn, Action, Rule
| order by TimeGenerated desc
```

## What I would add for production

- **Remote state** in an Azure Storage backend with state locking, and separate state per environment
- **Azure Policy** to block public IPs on workloads and require NSGs on every subnet
- **ExpressRoute or VPN gateway** in `GatewaySubnet` for on-premises connectivity, with redundant circuits
- **Private DNS zones and Private Endpoints** for PaaS services (no public endpoints)
- **Standard/Premium firewall** for threat-intel deny mode, IDPS and TLS inspection
- **VNet flow logs and Traffic Analytics** for full flow visibility
- **Pipeline deployment** (plan on pull request, manual approval, apply on merge) with a service principal using OIDC
- **Azure Bastion** for admin access instead of jump hosts

## Licence

MIT
