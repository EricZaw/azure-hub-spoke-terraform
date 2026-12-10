#!/usr/bin/env python3
"""Policy-as-code check for the hub-spoke design.

Reads a Terraform plan in JSON form and fails if the segmentation rules
of this design are broken, before anything reaches Azure:

  1. Every spoke subnet has an NSG and the spoke route table attached.
  2. Every spoke route table sends 0.0.0.0/0 to the firewall (VirtualAppliance)
     and does not learn BGP routes that could bypass it.
  3. Every NSG ends with an explicit deny-all inbound rule and has no
     "allow any port from anywhere/Internet" rule.
  4. No spoke-to-spoke peering: each spoke peers only with the hub.
  5. The firewall policy contains at least one Deny collection.

Usage:
    terraform plan -out tfplan
    terraform show -json tfplan > plan.json
    python scripts/validate_segmentation.py plan.json
"""

from __future__ import annotations

import json
import sys
from collections import defaultdict
from typing import Iterator

OPEN_SOURCES = {"*", "internet", "0.0.0.0/0", "any"}


def iter_resources(module: dict) -> Iterator[tuple[str, dict]]:
    """Yield (module_address, resource) for every resource in the plan tree."""
    for res in module.get("resources", []):
        yield module.get("address", ""), res
    for child in module.get("child_modules", []):
        yield from iter_resources(child)


def check_plan(plan: dict) -> list[str]:
    errors: list[str] = []
    root = plan.get("planned_values", {}).get("root_module", {})

    spoke_subnets: dict[str, set] = defaultdict(set)
    nsg_assoc: dict[str, set] = defaultdict(set)
    rt_assoc: dict[str, set] = defaultdict(set)
    peerings: list[tuple[str, str]] = []
    policy_has_deny = False
    policy_seen = False

    for mod, res in iter_resources(root):
        rtype, values = res.get("type"), res.get("values", {}) or {}
        is_spoke = mod.startswith("module.spoke")

        if rtype == "azurerm_subnet" and is_spoke:
            spoke_subnets[mod].add(res.get("index"))
        elif rtype == "azurerm_subnet_network_security_group_association" and is_spoke:
            nsg_assoc[mod].add(res.get("index"))
        elif rtype == "azurerm_subnet_route_table_association" and is_spoke:
            rt_assoc[mod].add(res.get("index"))

        elif rtype == "azurerm_route_table" and is_spoke:
            routes = values.get("route", []) or []
            default = [r for r in routes if r.get("address_prefix") == "0.0.0.0/0"]
            if not default or default[0].get("next_hop_type") != "VirtualAppliance":
                errors.append(f"{mod}: route table must send 0.0.0.0/0 to the firewall (VirtualAppliance)")
            if values.get("bgp_route_propagation_enabled", True):
                errors.append(f"{mod}: BGP route propagation must be disabled on spoke route tables")

        elif rtype == "azurerm_network_security_group":
            name = values.get("name", res.get("address"))
            rules = values.get("security_rule", []) or []
            inbound = [r for r in rules if str(r.get("direction", "")).lower() == "inbound"]
            has_deny_all = any(
                str(r.get("access", "")).lower() == "deny"
                and r.get("source_address_prefix") == "*"
                and r.get("destination_port_range") == "*"
                for r in inbound
            )
            if not has_deny_all:
                errors.append(f"{name}: missing explicit deny-all inbound rule")
            for r in inbound:
                if str(r.get("access", "")).lower() != "allow":
                    continue
                source = str(r.get("source_address_prefix") or "").lower()
                ports = [r.get("destination_port_range")] + list(r.get("destination_port_ranges") or [])
                if source in OPEN_SOURCES and "*" in ports:
                    errors.append(f"{name}: rule '{r.get('name')}' allows all ports from {source}")

        elif rtype == "azurerm_virtual_network_peering":
            peerings.append((mod, res.get("name")))

        elif rtype == "azurerm_firewall_policy_rule_collection_group":
            policy_seen = True
            for coll in values.get("network_rule_collection", []) or []:
                if str(coll.get("action", "")).lower() == "deny":
                    policy_has_deny = True

    for mod, subnets in spoke_subnets.items():
        if missing := subnets - nsg_assoc[mod]:
            errors.append(f"{mod}: subnets without NSG: {sorted(missing)}")
        if missing := subnets - rt_assoc[mod]:
            errors.append(f"{mod}: subnets without route table: {sorted(missing)}")

    for mod, name in peerings:
        if not mod.startswith("module.spoke") or name not in {"spoke_to_hub", "hub_to_spoke"}:
            errors.append(f"unexpected peering {mod}.{name}: spokes must peer only with the hub")

    if policy_seen and not policy_has_deny:
        errors.append("firewall policy has no Deny network rule collection")

    return errors


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    with open(argv[1], encoding="utf-8") as fh:
        plan = json.load(fh)

    errors = check_plan(plan)
    if errors:
        print("Segmentation check FAILED:")
        for e in errors:
            print(f"  - {e}")
        return 1
    print("Segmentation check passed: all spoke subnets are segmented and routed through the firewall.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
