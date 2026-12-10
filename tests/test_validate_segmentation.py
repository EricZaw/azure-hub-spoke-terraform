"""Unit tests for the segmentation policy check, using a trimmed sample plan."""

import copy
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

from validate_segmentation import check_plan  # noqa: E402

FIXTURE = json.loads((ROOT / "tests" / "fixtures" / "sample_plan.json").read_text())


def spoke(plan, key="prod"):
    for child in plan["planned_values"]["root_module"]["child_modules"]:
        if child["address"] == f'module.spoke["{key}"]':
            return child
    raise KeyError(key)


def test_good_plan_passes():
    assert check_plan(FIXTURE) == []


def test_missing_nsg_association_fails():
    plan = copy.deepcopy(FIXTURE)
    mod = spoke(plan)
    mod["resources"] = [
        r for r in mod["resources"]
        if not (r["type"] == "azurerm_subnet_network_security_group_association" and r["index"] == "db")
    ]
    assert any("without NSG" in e for e in check_plan(plan))


def test_default_route_must_hit_firewall():
    plan = copy.deepcopy(FIXTURE)
    rt = next(r for r in spoke(plan)["resources"] if r["type"] == "azurerm_route_table")
    rt["values"]["route"][0]["next_hop_type"] = "Internet"
    assert any("0.0.0.0/0" in e for e in check_plan(plan))


def test_any_any_allow_rule_fails():
    plan = copy.deepcopy(FIXTURE)
    nsg = next(r for r in spoke(plan)["resources"] if r["type"] == "azurerm_network_security_group")
    nsg["values"]["security_rule"].append({
        "name": "oops-allow-all", "priority": 300, "direction": "Inbound", "access": "Allow",
        "protocol": "*", "source_address_prefix": "Internet", "destination_port_range": "*",
        "destination_port_ranges": [],
    })
    assert any("allows all ports" in e for e in check_plan(plan))


def test_spoke_to_spoke_peering_fails():
    plan = copy.deepcopy(FIXTURE)
    spoke(plan)["resources"].append({
        "address": 'module.spoke["prod"].azurerm_virtual_network_peering.prod_to_nonprod',
        "type": "azurerm_virtual_network_peering", "name": "prod_to_nonprod", "values": {},
    })
    assert any("peer only with the hub" in e for e in check_plan(plan))
