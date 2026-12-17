"""Isolated development assertions for the ordinary opening slice."""
from pathlib import Path
from unittest import TestCase
from dataclasses import replace
from types import MappingProxyType
from datetime import datetime, timedelta
from uuid import uuid4

from tycoon_engine.modules import load_package, PackageError
from tycoon_engine.progression import initial_values
from tycoon_engine.scene import opening_anchor
from tycoon_engine.persistence import StateError, initialize_campaign
from tycoon_engine.time_activity import Calendar
from tycoon_engine.world import config, candidates
from tycoon_engine.economy import currencies

ROOT=Path(__file__).resolve().parents[1]

class TycoonIIIInitialPackageTest(TestCase):
    def setUp(self):
        self.package=load_package(ROOT/"campaign/package")

    def test_pinned_package_and_dormant_boundary(self):
        p=self.package
        self.assertEqual(p.module_id,"tycoon-iii")
        self.assertEqual(p.digest,load_package(ROOT/"campaign/package",expected_digest=p.digest).digest)
        self.assertEqual(p.capabilities,{"time","economy","progression","world","system"})
        from tycoon_engine.host import config
        self.assertEqual(config(p)["actor_id"],"protagonist")
        self.assertNotIn("spending_benefits",p.configuration["system"])
        self.assertNotIn("progression_rewards",p.configuration["system"])

    def test_initial_profiles_are_independent(self):
        p=self.package
        a=initial_values(p,"protagonist")
        self.assertEqual({k:a[k] for k in ("STR","AGI","END","INT","PER","WILL","PRE","LUCK")},
                         {"STR":"80","AGI":"90","END":"70","INT":"180","PER":"105","WILL":"100","PRE":"130","LUCK":"100"})
        self.assertEqual(a["business_finance"],"650")
        self.assertEqual(a["financial_reconciliation"],"500")
        self.assertEqual(a["spreadsheet_analysis"],"550")
        self.assertEqual(a["business_writing"],"240")
        self.assertEqual(a["research_quantitative"],"420")
        self.assertEqual(a["general_computer"],"300")
        self.assertEqual(a["cultivation_refinement"],"0")
        self.assertEqual(a["spiritual_reserve"],"0")
        b=initial_values(p,"npc.darren_voss")
        self.assertEqual(b["financial_operations"],"3000")
        self.assertEqual(b["INT"],"100")
        self.assertEqual(b["business_finance"],"0")

    def test_bad_override_rejected(self):
        p=self.package
        cfg=dict(p.configuration)
        progression=dict(cfg["progression"])
        progression["initial_values"]={"protagonist":{"LUCK":"0"}}
        cfg["progression"]=progression
        with self.assertRaises(StateError):
            initial_values(replace(p,configuration=cfg),"protagonist")
        progression["initial_values"]={"protagonist":{"unknown":"1"}}
        with self.assertRaises(StateError):
            initial_values(replace(p,configuration=cfg),"protagonist")

    def test_cash_deposit_and_scene_terms(self):
        p=self.package
        self.assertEqual(currencies(p),{"MRC":2})
        openings=p.initial_state["openings"]
        self.assertEqual(sum(x["amount_minor"] for x in openings),46500)
        self.assertEqual(p.configuration["economy"]["initial_asset_valuations"]["protagonist.deposit"]["amount_minor"],105000)
        self.assertEqual(opening_anchor(p)["location"],"loc.veylan.halcyon_hq")
        cal=Calendar.from_config(p.configuration["time"])
        self.assertEqual(cal.date_at(0),datetime(2026,12,7,17,40))
        self.assertEqual(cal.reference_date_at(0),datetime(2026,12,7,14,40))
        self.assertEqual(cal.date_at(0,offset_minutes=-300),datetime(2026,12,7,9,40))
        self.assertEqual(cal.date_at(0).weekday(),0)
        self.assertEqual(cal.civil_day(379),1)
        self.assertEqual(cal.civil_day(380),2)
        due={x["id"]:x["next_tick"] for x in p.initial_state["periods"]}
        self.assertEqual(due["enterprise_close"],cal.next_boundary(0,"monthly"))
        self.assertEqual(due["world_check"],10080)

    def test_development_initialization_guard_before_connection(self):
        with self.assertRaisesRegex(StateError,"development-only"):
            initialize_campaign("not-a-connection",uuid4(),self.package)

    def test_initial_director_eligibility_no_draw(self):
        p=self.package
        profile=config(p)["conflicts"]["status_defense"]
        inp={"stage":1,"grievance":2,"pending":False,"beliefs":{"halcyon.feasible_threat":{"belief":"yes"}}}
        self.assertEqual(dict(candidates(profile,inp)),{"hold_1":3,"probe_1":5,"contest_1":5})
        inp["pending"]=True
        self.assertEqual(candidates(profile,inp),[])
