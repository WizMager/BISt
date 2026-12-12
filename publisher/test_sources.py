import json
import unittest

from sources import ORDER, list_variants, wowhead_sets


class EquipmentTabsTest(unittest.TestCase):
    def test_named_outfits_with_nested_gear_tables(self):
        def tab(label, item):
            slots = (*ORDER[:10], "Finger", "Trinket", "Weapon")
            rows = "".join(f"[tr][td]{slot}[/td][td][item={item}][/td][/tr]" for slot in slots)
            gear = f"[table][tr][td]Slot[/td][td]Name[/td][/tr]{rows}[/table]"
            return f'[tab name="{label}"][tabs][tab name=Gear]{gear}[/tab][/tabs][/tab]'

        body = "[tabs]" + tab("Raid BiS", 101) + tab("Future phase / Light", 202)
        body += '[tab name="Next tier"]Coming soon[/tab][/tabs]'
        body += '[tabs][tab name="Trinket alternatives"]Some items[/tab][/tabs]'
        sets = wowhead_sets(body, "Mage")
        self.assertEqual(list(sets), ["Raid BiS", "Future phase / Light", "Next tier"])
        self.assertIn("Head:101:", sets["Raid BiS"])
        self.assertNotIn("202", sets["Raid BiS"])
        self.assertIn("Head:202:", sets["Future phase / Light"])
        self.assertEqual(sets["Next tier"], "unavailable")

    def test_wowtbc_new_tier_uses_source_label_and_rows(self):
        def gear(item):
            return {slot.lower(): [{"id": item}] for slot in (*ORDER[:10], "Finger", "Trinket", "Weapon")}

        presets = {"pre-raid": {"gear": gear(101)}, "new-tier": {"name": "New Tier", "gear": gear(202)},
                   "simmed": True, "caps": {"20": {"head": [303]}}}
        page = {"result": {"pageContext": {"spec": "arcane-mage", "bisList": presets}}}
        sets = list_variants(json.dumps(page).encode(), "wowtbc", "Mage", "Arcane")
        self.assertEqual(list(sets), ["New Tier", "Pre Raid", "Level 20"])
        self.assertIn("Head:202:", sets["New Tier"])
        self.assertEqual(sets["Level 20"], "Head:303:")


if __name__ == "__main__":
    unittest.main()
