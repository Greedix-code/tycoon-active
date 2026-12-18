"""Integration tests against disposable CI databases, never production."""
import os
from pathlib import Path
import unittest
from uuid import uuid4
from concurrent.futures import ThreadPoolExecutor
from time import perf_counter
import json

import psycopg
from psycopg import sql
from psycopg.conninfo import make_conninfo
from tycoon_engine.modules import load_package
from tycoon_engine.time_store import AdvanceTime, ResumeTime
from tycoon_engine.economy import Payment, Refund, open_account
from tycoon_engine.enterprise_changes import EquityPurchase, RateChange
from tycoon_engine.progression import ApplyEffect, initialize_character
from tycoon_engine.breakthrough import ReserveBreakthrough, ResolveBreakthrough
from tycoon_engine.rewards import ActivateReward, SpecifyReward
from tycoon_engine.milestones import MissionDecision
from psycopg.rows import dict_row
from tycoon_engine.persistence import CampaignStore, Context, RecordFact, StateError, initialize_campaign

ROOT=Path(__file__).resolve().parents[1]
ADMIN=os.environ.get("TYCOON_TEST_ADMIN_DSN")

@unittest.skipUnless(ADMIN,"disposable PostgreSQL required")
class PersistenceTest(unittest.TestCase):
    def setUp(self):
        self.db=self.role="tycoon_ci_"+uuid4().hex
        secret=uuid4().hex
        self.addCleanup(self.cleanup_db)
        with psycopg.connect(ADMIN,autocommit=True) as c:
            c.execute(sql.SQL("CREATE ROLE {} LOGIN PASSWORD {}").format(sql.Identifier(self.role),sql.Literal(secret)))
            c.execute(sql.SQL("CREATE DATABASE {}").format(sql.Identifier(self.db)))
            c.execute(sql.SQL("REVOKE ALL ON DATABASE {} FROM PUBLIC").format(sql.Identifier(self.db)))
            c.execute(sql.SQL("GRANT CONNECT ON DATABASE {} TO {}").format(sql.Identifier(self.db),sql.Identifier(self.role)))
        self.owner=make_conninfo(ADMIN,dbname=self.db)
        self.runtime=make_conninfo(self.owner,user=self.role,password=secret)
        with psycopg.connect(self.owner) as c:
            c.execute((ROOT/"sql/001_foundation.sql").read_text())
            c.execute((ROOT/"sql/002_time.sql").read_text())
            c.execute((ROOT/"sql/003_economy.sql").read_text())
            c.execute((ROOT/"sql/004_enterprises.sql").read_text())
            c.execute((ROOT/"sql/005_progression.sql").read_text())
            c.execute((ROOT/"sql/006_system.sql").read_text())
            c.execute((ROOT/"sql/007_world.sql").read_text())
            c.execute((ROOT/"sql/008_context.sql").read_text())
            c.execute((ROOT/"sql/009_authority.sql").read_text())
            if self._testMethodName!="test_schema_v1_upgrade_preserves_existing_state":
                c.execute((ROOT/"sql/010_generation.sql").read_text())
                c.execute((ROOT/"sql/011_system_host.sql").read_text())
                c.execute((ROOT/"sql/012_system_award.sql").read_text())
                c.execute((ROOT/"sql/013_system_day.sql").read_text())
                c.execute((ROOT/"sql/014_system_choices.sql").read_text())
                c.execute((ROOT/"sql/015_system_spending.sql").read_text())
                c.execute((ROOT/"sql/016_system_award_specification.sql").read_text())
                c.execute((ROOT/"sql/017_system_offers.sql").read_text())
                c.execute((ROOT/"sql/018_system_earned.sql").read_text())
                c.execute((ROOT/"sql/019_system_achievement_expiry.sql").read_text())
                c.execute((ROOT/"sql/020_system_offer_boundary.sql").read_text())
                c.execute((ROOT/"sql/021_system_site_claim.sql").read_text())
                c.execute((ROOT/"sql/022_system_physical_lot.sql").read_text())
                c.execute((ROOT/"sql/023_system_resource_store.sql").read_text())
                c.execute((ROOT/"sql/024_obligations.sql").read_text())
            grants=["GRANT USAGE ON SCHEMA tycoon TO {}",
                "GRANT SELECT ON ALL TABLES IN SCHEMA tycoon TO {}",
                "GRANT INSERT ON tycoon.operation,tycoon.narrative_fact TO {}",
                "GRANT UPDATE(revision,verification_required,tick) ON tycoon.campaign TO {}",
                "GRANT INSERT ON tycoon.activity,tycoon.appointment,tycoon.activity_progression,tycoon.continuous_progression TO {}",
                "GRANT UPDATE(progress_n,progress_d,halted) ON tycoon.activity TO {}",
                "GRANT UPDATE(status) ON tycoon.appointment TO {}",
                "GRANT UPDATE(next_tick) ON tycoon.period TO {}",
                "GRANT INSERT,UPDATE,DELETE ON tycoon.time_pending TO {}",
                "GRANT INSERT ON tycoon.time_occurrence TO {}",
                "GRANT INSERT ON tycoon.settlement,tycoon.posting TO {}",
                "GRANT INSERT ON tycoon.account,tycoon.enterprise,tycoon.period TO {}",
                "GRANT UPDATE(balance) ON tycoon.account TO {}",
                "GRANT INSERT ON tycoon.enterprise_close TO {}",
                "GRANT UPDATE(last_tick,revenue_remainder,cost_remainder,revenue_n,revenue_d,cost_n,cost_d,distribution_n,distribution_d) ON tycoon.enterprise TO {}",
                "GRANT INSERT,DELETE ON tycoon.equity TO {}",
                "GRANT UPDATE(owner_id) ON tycoon.asset TO {}",
                "GRANT INSERT ON tycoon.progression_application,tycoon.character_grant,tycoon.breakthrough TO {}",
                "GRANT UPDATE(status,resolved_request) ON tycoon.breakthrough TO {}",
                "GRANT INSERT,UPDATE ON tycoon.character_modifier TO {}",
                "GRANT UPDATE(value) ON tycoon.character_value TO {}",
                "GRANT INSERT ON tycoon.character,tycoon.character_value TO {}",
                "GRANT INSERT ON tycoon.spending_benefit,tycoon.benefit_adjustment,tycoon.rng_stream,tycoon.rng_draw,tycoon.reward TO {}",
                "GRANT UPDATE(next_counter) ON tycoon.rng_stream TO {}",
                "GRANT UPDATE(status,delivered_request,specified_request,effect_id,specification) ON tycoon.reward TO {}",
                "GRANT INSERT ON tycoon.milestone,tycoon.milestone_evidence,tycoon.system_evolution TO {}",
                "GRANT UPDATE(status,progress,updated_request,reward_source) ON tycoon.milestone TO {}",
                "GRANT INSERT ON tycoon.world_check TO {}",
                "GRANT UPDATE(manifestation,resolved_request) ON tycoon.world_check TO {}",
                "GRANT INSERT ON tycoon.world_agenda TO {}",
                "GRANT UPDATE(progress) ON tycoon.world_agenda TO {}",
                "GRANT INSERT ON tycoon.world_tension TO {}",
                "GRANT UPDATE(stage,last_check,grievance) ON tycoon.world_tension TO {}",
                "GRANT INSERT,UPDATE ON tycoon.actor_belief TO {}",
                "GRANT INSERT,UPDATE ON tycoon.scene_anchor,tycoon.narrative_thread TO {}",
                "GRANT INSERT ON tycoon.operation_principal TO {}",
                "GRANT UPDATE(verified) ON tycoon.operation TO {}"]
            if self._testMethodName!="test_schema_v1_upgrade_preserves_existing_state":
                grants.extend(["GRANT UPDATE(status,awakening_tick,awakening_request,cause_request,level,evolution,sp,xp_n,xp_d,xp_highwater) ON tycoon.system_host TO {}",
                               "GRANT INSERT ON tycoon.system_draw_credit,tycoon.system_award,tycoon.system_day,tycoon.system_sign_in,tycoon.system_store_purchase,tycoon.system_spend,tycoon.system_spend_adjustment,tycoon.system_cash_event,tycoon.system_evolution_unlock,tycoon.system_award_specification,tycoon.system_offer_check,tycoon.system_offer,tycoon.system_earned_xp,tycoon.system_site_encounter,tycoon.system_site_claim,tycoon.system_physical_lot,tycoon.system_custody_event,tycoon.system_resource_offer,tycoon.system_resource_use TO {}",
                               "GRANT INSERT ON tycoon.asset TO {}",
                               "GRANT UPDATE(quantity,custody,location_id,updated_request) ON tycoon.system_physical_lot TO {}",
                               "GRANT UPDATE(status,decided_request,completed_request,expired_request,expired_tick) ON tycoon.system_offer TO {}",
                               "GRANT UPDATE(status) ON tycoon.system_draw_credit TO {}",
                                "GRANT INSERT ON tycoon.obligation,tycoon.obligation_close TO {}",
                                "GRANT UPDATE(last_tick,remainder,arrears,active,ended_request) ON tycoon.obligation TO {}",
                                "GRANT DELETE ON tycoon.period TO {}"])
            for grant in grants:
                c.execute(sql.SQL(grant).format(sql.Identifier(self.role)))
        self.package=load_package(ROOT/"tests/fixtures/trade")
        self.identity=uuid4()
        if self._testMethodName=="test_schema_v1_upgrade_preserves_existing_state":
            from tycoon_engine import ENGINE_VERSION
            from secrets import token_bytes
            with psycopg.connect(self.owner) as c:
                c.execute("""INSERT INTO tycoon.campaign
                    (campaign_id,module_id,module_version,module_digest,engine_version,schema_version)
                    VALUES (%s,%s,%s,%s,%s,1)""",
                    (self.identity,self.package.module_id,self.package.module_version,self.package.digest,ENGINE_VERSION))
                c.execute("INSERT INTO tycoon.rng_seed VALUES (%s,'hmac-sha256-v1',%s)",(self.identity,token_bytes(32)))
        elif not self._testMethodName.startswith("test_module_initialization_"):
            initialize_campaign(self.owner,self.identity,self.package)
        self.store=CampaignStore(self.runtime,self.identity,self.package)

    def test_module_initialization_tycoon_iii_opening(self):
        # setUp deliberately leaves this disposable database empty.
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        scene=store.scene_context(visibility="gm")
        self.assertEqual(scene["tick"],0)
        self.assertEqual(scene["location"],"loc.veylan.halcyon_hq")
        self.assertEqual(scene["host"],{"actor_id":"protagonist","status":"dormant"})
        with self.assertRaisesRegex(StateError,"not awakened"):
            store.reward_view("protagonist")
        player=store.scene_context(visibility="player")
        self.assertNotIn("host",player)
        self.assertIsNone(player["scene_objective"])
        self.assertNotIn("actor_beliefs",player)
        self.assertNotIn("pending_rewards",player)
        from tycoon_engine.economy import holdings
        from tycoon_engine.progression import read
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            wealth=holdings(c,package,"protagonist")
            self.assertEqual(wealth["cash_minor"],{"MRC":"46500"})
            self.assertEqual(wealth["known_asset_value_minor"],{"MRC":"105000"})
            self.assertEqual(read(c,package,"protagonist",0)[0]["INT"],"180")
            self.assertEqual(read(c,package,"npc.darren_voss",0)[0]["INT"],"100")
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],0)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.reward").fetchone()["n"],0)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.system_evolution").fetchone()["n"],0)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.operation").fetchone()["n"],0)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.world_check").fetchone()["n"],0)
        with self.assertRaises(psycopg.Error):
            initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(holdings(c,package,"protagonist")["cash_minor"],{"MRC":"46500"})

    def test_module_initialization_tycoon_iii_awakening(self):
        from tycoon_engine.host import AwakenHost
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        self.assertEqual(store.host_view("protagonist")["status"],"dormant")
        request=AwakenHost(Context(self.identity,1,0,uuid4()),"protagonist",uuid4(),"synthetic-awakening-authority")
        with self.assertRaisesRegex(StateError,"prior verified"):
            store.awaken_host(request)
        self.assertEqual(store.holdings("protagonist")["cash_minor"],{"MRC":"46500"})
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic meaningful opening decision.","gm","synthetic-authority")
        store.record_fact(cause)
        request=AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-awakening-authority")
        result=store.awaken_host(request)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(result["receipt"]["host"]["credits"],{"standard":3,"premium":1,"supreme":0})
        self.assertEqual(store.holdings("protagonist")["cash_minor"],{"MRC":"10046500"})
        self.assertEqual(store.awaken_host(request),result)
        self.assertEqual(store.host_view("protagonist")["level"],"1")
        self.assertEqual(store.host_view("protagonist")["sp"],"100")
        with self.assertRaisesRegex(StateError,"already awakened"):
            store.awaken_host(AwakenHost(Context(self.identity,1,2,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],0)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.system_draw_credit").fetchone()["n"],4)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.reward").fetchone()["n"],0)

    def batch_day_fixture(self,alternate_currency=False):
        """Explicit disposable package for isolated daily ledger tests.
        Production-like contextual boundary behavior is tested separately."""
        from tempfile import TemporaryDirectory
        import shutil
        temp=TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root=Path(temp.name)/"package"
        shutil.copytree(ROOT/"campaign/package",root)
        path=root/"system.json"
        data=json.loads(path.read_text())
        data["offer_boundary_mode"]="batch_fixture"
        path.write_text(json.dumps(data))
        if alternate_currency:
            path=root/"economy.json"
            data=json.loads(path.read_text())
            data["currencies"]["TEST"]=2
            path.write_text(json.dumps(data))
        return load_package(root)

    def initialize_draw_fixture(self,attribute,alternate_currency=False):
        """Select a deterministic synthetic test seed, never a live campaign seed."""
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.host_draw import config,purpose
        from tycoon_engine.rng import select
        package=self.batch_day_fixture(alternate_currency)
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic scene evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            credit=c.execute("SELECT id FROM tycoon.system_draw_credit WHERE credit_class='standard' ORDER BY source_ordinal LIMIT 1").fetchone()["id"]
            g=config(package)
            for n in range(10000):
                seed=n.to_bytes(32,"big")
                theme=select(seed,"system.draw.theme",0,purpose(g,credit,"theme"),g["themes"])
                category=select(seed,"system.draw.category",0,purpose(g,credit,"category"),[(k,1) for k in g["categories"][theme]])
                if (category==attribute if isinstance(attribute,str) else (category=="attribute")==attribute):
                    c.execute("UPDATE tycoon.rng_seed SET seed=%s",(seed,))
                    break
            else:
                self.fail("could not establish deterministic synthetic draw context")
        return package,store

    def test_module_initialization_tycoon_iii_attribute_draw(self):
        from tycoon_engine.host_draw import ClaimCredit,config
        from tycoon_engine.progression import read,exact
        package,store=self.initialize_draw_fixture(True)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            before=read(c,package,"protagonist",0)[0]
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],0)
        request=ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","synthetic-authority")
        result=store.claim_credit(request)
        award=result["receipt"]["award"]
        self.assertEqual(award["status"],"delivered")
        self.assertEqual(award["category"],"attribute")
        g=config(package)
        amount=g["attribute_magnitudes"][g["rarities"].index(award["rarity"])]
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            after=read(c,package,"protagonist",0)[0]
            self.assertEqual(exact(after[award["attribute_id"]])-exact(before[award["attribute_id"]]),amount)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],4)
        self.assertEqual(store.claim_credit(request),result)
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        self.assertEqual(store.host_view("protagonist")["sp"],"100")
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],2)

    def test_module_initialization_tycoon_iii_pending_draw(self):
        from tycoon_engine.host_draw import ClaimCredit
        package,store=self.initialize_draw_fixture(False)
        request=ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","synthetic-authority")
        result=store.claim_credit(request)
        self.assertEqual(result["receipt"]["award"]["status"],"pending_specification")
        self.assertEqual(store.claim_credit(request),result)
        self.assertEqual(len(store.host_pending_awards("protagonist")["awards"]),1)
        with self.assertRaisesRegex(StateError,"pending award"):
            store.claim_credit(ClaimCredit(Context(self.identity,1,3,uuid4()),"protagonist","standard","synthetic-authority"))
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],3)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.progression_application").fetchone()["n"],0)

    def test_module_initialization_tycoon_iii_ordinary_training(self):
        from tycoon_engine.scheduling import ScheduleActivity
        from tycoon_engine.progression import read,exact
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        study=ScheduleActivity(Context(self.identity,1,0,uuid4()),"practice_business_finance",
                               "protagonist",0,60,"synthetic-study-authority")
        store.schedule(study)
        store.advance_time(AdvanceTime(Context(self.identity,1,1,uuid4()),60,"synthetic-authority"))
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            values=read(c,package,"protagonist",60)[0]
            self.assertEqual(exact(values["business_finance"]),670)
            self.assertEqual(values["INT"],"180")
            # Synthetic boundary setup only; never mutate real game state this way.
            c.execute("UPDATE tycoon.character_value SET value='359/4' WHERE actor_id='protagonist' AND definition_id='END'")
        train=ScheduleActivity(Context(self.identity,1,2,uuid4()),"condition_END",
                               "protagonist",60,120,"synthetic-training-authority")
        store.schedule(train)
        result=store.advance_time(AdvanceTime(Context(self.identity,1,3,uuid4()),180,"synthetic-authority"))
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(read(c,package,"protagonist",180)[0]["END"],"723/8")
        self.assertEqual(len(result["receipt"]["progression"]["intervals"]),2)

    def test_module_initialization_tycoon_iii_elapsed_days(self):
        from tycoon_engine.host import AwakenHost
        package=self.batch_day_fixture()
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        store.advance_time(AdvanceTime(Context(self.identity,1,0,uuid4()),2000,"synthetic-authority"))
        self.assertEqual(store.holdings("protagonist")["cash_minor"],{"MRC":"46500"})
        cause=RecordFact(Context(self.identity,1,1,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,2,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        store.advance_time(AdvanceTime(Context(self.identity,1,3,uuid4()),3439,"synthetic-authority"))
        self.assertEqual(store.host_view("protagonist")["sp"],"100")
        req=AdvanceTime(Context(self.identity,1,4,uuid4()),4880,"synthetic-authority")
        result=store.advance_time(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(len(result["receipt"]["host_daily"]["days"]),2)
        self.assertEqual(store.host_view("protagonist")["sp"],"120")
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],5)
        self.assertEqual(store.holdings("protagonist")["cash_minor"],{"MRC":"12046500"})
        self.assertEqual(store.advance_time(req),result)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw WHERE stream LIKE 'system.draw.%'").fetchone()["n"],0)
            self.assertEqual([r["tick"] for r in c.execute("SELECT tick FROM tycoon.system_day ORDER BY day_index").fetchall()],[3440,4880])

    def test_module_initialization_tycoon_iii_daily_purchase_composite(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.composite import PurchaseAndAdvance
        package=self.batch_day_fixture()
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind) VALUES ('vendor','vendor','vendor','MRC','ordinary')")
        req=PurchaseAndAdvance(Context(self.identity,1,2,uuid4()),"protagonist.checking","vendor","MRC",1000,"synthetic_purchase","synthetic-authority",1440)
        result=store.purchase_and_advance(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(store.holdings("protagonist")["cash_minor"],{"MRC":"11045500"})
        self.assertEqual(store.host_view("protagonist")["sp"],"110")

    def test_module_initialization_tycoon_iii_daily_sign_in(self):
        from tycoon_engine.host_choices import DailySignIn
        package,store=self.initialize_draw_fixture(True)
        req=DailySignIn(Context(self.identity,1,2,uuid4()),"protagonist",True,"synthetic-authority")
        result=store.daily_sign_in(req)
        self.assertEqual(result["receipt"]["sign_in"]["day_index"],0)
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],4)
        self.assertEqual(store.daily_sign_in(req),result)
        with self.assertRaisesRegex(StateError,"already claimed"):
            store.daily_sign_in(DailySignIn(Context(self.identity,1,3,uuid4()),"protagonist",True,"synthetic-authority"))
        store.advance_time(AdvanceTime(Context(self.identity,1,3,uuid4()),1440,"synthetic-authority"))
        result=store.daily_sign_in(DailySignIn(Context(self.identity,1,4,uuid4()),"protagonist",False,"synthetic-authority"))
        self.assertEqual(result["receipt"]["award"]["credit_id"],result["receipt"]["sign_in"]["credit_id"])
        self.assertEqual(result["receipt"]["sign_in"]["day_index"],1)
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],5)

    def test_module_initialization_tycoon_iii_store_purchase(self):
        from tycoon_engine.host_choices import StorePurchase
        from tycoon_engine.progression import read,exact
        package,store=self.initialize_draw_fixture(True)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            before=exact(read(c,package,"protagonist",0)[0]["INT"])
        req=StorePurchase(Context(self.identity,1,2,uuid4()),"protagonist","attribute",2,"INT","synthetic-authority")
        result=store.host_store_purchase(req)
        self.assertEqual(store.host_store_purchase(req),result)
        self.assertEqual(store.host_view("protagonist")["sp"],"80")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(exact(read(c,package,"protagonist",0)[0]["INT"]),before+2)
        store.host_store_purchase(StorePurchase(Context(self.identity,1,3,uuid4()),"protagonist","standard",4,None,"synthetic-authority"))
        self.assertEqual(store.host_view("protagonist")["sp"],"0")
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],7)
        with self.assertRaisesRegex(StateError,"insufficient"):
            store.host_store_purchase(StorePurchase(Context(self.identity,1,4,uuid4()),"protagonist","attribute",1,"INT","synthetic-authority"))
        store.advance_time(AdvanceTime(Context(self.identity,1,4,uuid4()),1440,"synthetic-authority"))
        self.assertEqual(store.host_view("protagonist")["sp"],"10")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw WHERE stream LIKE 'system.draw.%'").fetchone()["n"],0)



    def test_module_initialization_closed_obligation_arrears_settlement(self):
        """A terminated contract's debt can still be settled and verified later."""
        from tycoon_engine.obligations import RegisterObligation,EndObligation,SettleObligation
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind,balance)
                VALUES ('debtor','debtor','debtor','MRC','ordinary',0),
                       ('supplier','supplier','supplier','MRC','ordinary',0),
                       ('financier','financier','financier','MRC','ordinary',20000)""")
        store.register_obligation(RegisterObligation(Context(self.identity,1,0,uuid4()),
            "synthetic.expired","debtor","supplier","MRC",10000,60,"Synthetic commitment","fixture"))
        store.advance_time(AdvanceTime(Context(self.identity,1,1,uuid4()),60,"fixture"))
        ended=EndObligation(Context(self.identity,1,2,uuid4()),
            "synthetic.expired","Synthetically concluded","fixture")
        self.assertEqual(store.end_obligation(ended)["receipt"]["obligation_close"]["arrears_after_minor"],"10000")
        with self.assertRaisesRegex(StateError,"no available funds"):
            store.settle_obligation(SettleObligation(Context(self.identity,1,3,uuid4()),
                "synthetic.expired","fixture"))
        store.settle_payment(Payment(Context(self.identity,1,3,uuid4()),"transfer",
            "financier","debtor","MRC",10000,"synthetic_funding","fixture"))
        request=SettleObligation(Context(self.identity,1,4,uuid4()),"synthetic.expired","fixture")
        result=store.settle_obligation(request)
        self.assertEqual(result["receipt"]["arrears_after_minor"],"0")
        self.assertEqual(result["receipt"]["paid_minor"],"10000")
        self.assertEqual(store.settle_obligation(request),result)
        from tycoon_engine.gameplay import Gameplay
        self.assertEqual(Gameplay(store).inspect("obligations","debtor")["detail"]["obligations"][0]["arrears_minor"],"0")
        with self.assertRaisesRegex(StateError,"no unpaid"):
            store.settle_obligation(SettleObligation(Context(self.identity,1,5,uuid4()),
                "synthetic.expired","fixture"))
    def test_module_initialization_recurring_wages_rent_and_proration(self):
        """Clock-driven agreements settle wages/rent and a prorated final period."""
        import asyncio
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        from mcp.client import Client
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind,balance)
                VALUES ('employer','employer','employer','MRC','ordinary',1000000),
                       ('landlord','landlord','landlord','MRC','ordinary',0)""")
        game=Gameplay(store)
        async def setup():
            async with Client(build_test_server(game),mode="legacy") as client:
                ref=(await self.mcp_result(client,"load",{}))["next_context"]
                wage={"kind":"register_obligation","obligation_id":"synthetic.wages",
                      "payer":"employer","recipient":"protagonist.checking",
                      "currency":"MRC","amount":"1200.00","interval_ticks":60,
                      "terms":"Synthetic recurring wages","authority_ref":"fixture"}
                first=await self.mcp_result(client,"commerce",{"ref":ref,"action":wage})
                self.assertEqual(first["status"],"verified")
                self.assertEqual((await self.mcp_result(client,"commerce",{"ref":ref,"action":wage}))["status"],"verified")
                rent={"kind":"register_obligation","obligation_id":"synthetic.rent",
                      "payer":"protagonist.checking","recipient":"landlord",
                      "currency":"MRC","amount":"600.00","interval_ticks":60,
                      "terms":"Synthetic recurring rent","authority_ref":"fixture"}
                second=await self.mcp_result(client,"commerce",{"ref":first["next_context"],"action":rent})
                self.assertEqual(second["status"],"verified")
        asyncio.run(setup())
        registered=game.inspect("obligations","protagonist")
        self.assertEqual(registered["status"],"verified")
        self.assertEqual({r["id"] for r in registered["detail"]["obligations"]},
                         {"synthetic.wages","synthetic.rent"})
        req=AdvanceTime(Context(self.identity,1,2,uuid4()),60,"fixture")
        advance=store.advance_time(req)
        self.assertEqual(advance["status"],"verified")
        self.assertEqual([(r["obligation_id"],r["paid_minor"]) for r in advance["receipt"]["obligations"]],
                         [("synthetic.rent","60000"),("synthetic.wages","120000")])
        self.assertEqual(store.advance_time(req),advance)
        self.assertEqual(store.holdings("protagonist")["cash_minor"]["MRC"],"106500")
        store.advance_time(AdvanceTime(Context(self.identity,1,3,uuid4()),90,"fixture"))
        from tycoon_engine.obligations import EndObligation
        end=EndObligation(Context(self.identity,1,4,uuid4()),"synthetic.wages","Synthetic end of employment","fixture")
        result=store.end_obligation(end)
        self.assertEqual(result["receipt"]["obligation_close"]["charge_minor"],"60000")
        self.assertEqual(result["receipt"]["obligation_close"]["paid_minor"],"60000")
        self.assertEqual(store.end_obligation(end),result)
        future=store.advance_time(AdvanceTime(Context(self.identity,1,5,uuid4()),120,"fixture"))
        self.assertEqual([r["obligation_id"] for r in future["receipt"]["obligations"]],["synthetic.rent"])
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.obligation_close").fetchone()["n"],4)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.settlement WHERE purpose LIKE 'obligation:%'").fetchone()["n"],4)
            self.assertFalse(c.execute("SELECT active FROM tycoon.obligation WHERE id='synthetic.wages'").fetchone()["active"])

    def test_module_initialization_obligation_arrears_and_recovery(self):
        """Unfunded obligations retain debt, never mint cash or stop world time."""
        from tycoon_engine.obligations import RegisterObligation
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind,balance)
                VALUES ('poor','poor','poor','MRC','ordinary',10000),
                       ('creditor','creditor','creditor','MRC','ordinary',0),
                       ('funding','funding','funding','MRC','ordinary',100000)""")
        store.register_obligation(RegisterObligation(Context(self.identity,1,0,uuid4()),
            "synthetic.debt","poor","creditor","MRC",30000,60,"Synthetic service due","fixture"))
        first=store.advance_time(AdvanceTime(Context(self.identity,1,1,uuid4()),60,"fixture"))
        self.assertEqual(first["receipt"]["obligations"][0]["arrears_after_minor"],"20000")
        self.assertEqual(first["receipt"]["obligations"][0]["paid_minor"],"10000")
        from tycoon_engine.gameplay import Gameplay
        owed=Gameplay(store).inspect("obligations","poor")
        self.assertEqual(owed["detail"]["obligations"][0]["arrears_minor"],"20000")
        store.settle_payment(Payment(Context(self.identity,1,2,uuid4()),"transfer",
            "funding","poor","MRC",50000,"synthetic_funding","fixture"))
        req=AdvanceTime(Context(self.identity,1,3,uuid4()),120,"fixture")
        second=store.advance_time(req)
        self.assertEqual(second["receipt"]["obligations"][0]["paid_minor"],"50000")
        self.assertEqual(second["receipt"]["obligations"][0]["arrears_after_minor"],"0")
        self.assertEqual(store.advance_time(req),second)
    def test_module_initialization_tycoon_iii_qualified_spending_and_refund(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.composite import PurchaseAndAdvance
        package=self.batch_day_fixture()
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind) VALUES ('vendor','vendor','vendor','MRC','ordinary')")
        req=PurchaseAndAdvance(Context(self.identity,1,2,uuid4()),"protagonist.checking","vendor","MRC",1000000,"synthetic_purchase","synthetic-authority",1440,None,"synthetic-independent-consideration")
        result=store.purchase_and_advance(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(result["receipt"]["host_spending"]["cash"]["gross_minor"],"2000000")
        self.assertEqual(store.host_view("protagonist")["xp"],"10")
        self.assertEqual(store.host_view("protagonist")["level"],"2")
        self.assertEqual(store.host_view("protagonist")["sp"],"120")
        self.assertEqual(result["receipt"]["host_daily"]["dividend_minor"],"2000000")
        refund=Refund(Context(self.identity,1,3,uuid4()),req.context.request_id,500000,"synthetic-return")
        r=store.settle_payment(refund)
        self.assertEqual(r["receipt"]["host_spending"]["cash"]["gross_minor"],"-1000000")
        self.assertEqual(store.host_view("protagonist")["xp"],"5")
        self.assertEqual(store.host_view("protagonist")["level"],"2")
        self.assertEqual(store.host_view("protagonist")["sp"],"120")
        self.assertEqual(store.settle_payment(refund),r)


    def test_module_initialization_tycoon_iii_pending_spending_resolution(self):
        """A later judgment settles only refunded-net consideration at frozen terms."""
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        from tycoon_engine.host import AwakenHost
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","fixture")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",
                                    cause.context.request_id,"fixture"))
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind) VALUES ('vendor','vendor','vendor','MRC','ordinary')")
        purchase=Payment(Context(self.identity,1,2,uuid4()),"purchase","protagonist.checking",
                         "vendor","MRC",1000000,"synthetic_purchase","fixture")
        original=store.settle_payment(purchase)
        self.assertEqual(original["receipt"]["host_spending"]["classification"]["classification"],"pending")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        refunded=store.settle_payment(Refund(Context(self.identity,1,3,uuid4()),
                                             purchase.context.request_id,500000,"fixture"))
        self.assertEqual(refunded["receipt"]["host_spending"]["classification"]["classification"],"pending")
        game=Gameplay(store)
        async def run():
            async with Client(build_test_server(game),mode="legacy") as client:
                ref=(await self.mcp_result(client,"load",{}))["next_context"]
                action={"kind":"resolve_spending","purchase_id":str(purchase.context.request_id),
                        "classification":"eligible","evidence_ref":"GM attests verified independent vendor consideration",
                        "authority_ref":"fixture"}
                result=await self.mcp_result(client,"commerce",{"ref":ref,"action":action})
                self.assertEqual(result["status"],"verified")
                self.assertEqual(result["outcome"]["net_consideration_minor"],"500000")
                self.assertEqual(result["outcome"]["host_spending"]["cash"]["gross_minor"],"1000000")
                self.assertEqual(result["outcome"]["host_spending"]["xp_delta"],"5")
                self.assertEqual((await self.mcp_result(client,"commerce",{"ref":ref,"action":action}))["status"],"verified")
                retry=await self.mcp_result(client,"commerce",{"ref":result["next_context"],"action":action})
                self.assertEqual(retry["status"],"rejected")
                self.assertEqual(store.host_view("protagonist")["xp"],"5")
        asyncio.run(run())
        final_refund=Refund(Context(self.identity,1,5,uuid4()),
                            purchase.context.request_id,500000,"fixture")
        final=store.settle_payment(final_refund)
        self.assertEqual(final["receipt"]["host_spending"]["xp_delta"],"-5")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        self.assertEqual(store.settle_payment(final_refund),final)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.system_spend_adjustment").fetchone()["n"],2)
            self.assertEqual(c.execute("SELECT classification FROM tycoon.system_spend").fetchone()["classification"],"pending")

    def test_module_initialization_tycoon_iii_cash_obligation(self):
        from tycoon_engine.host import AwakenHost
        package=self.batch_day_fixture()
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind) VALUES ('vendor','vendor','vendor','MRC','ordinary'),('other','other','other','MRC','ordinary')")
        purchase=Payment(Context(self.identity,1,2,uuid4()),"purchase","protagonist.checking","vendor","MRC",1000000,"synthetic_purchase","synthetic-authority",None,"synthetic-independent-consideration")
        store.settle_payment(purchase)
        # Independent transfer consumes available liquidity, not a second purchase.
        store.settle_payment(Payment(Context(self.identity,1,3,uuid4()),"transfer","protagonist.checking","other","MRC",11043000,"synthetic_transfer","synthetic-authority"))
        result=store.settle_payment(Refund(Context(self.identity,1,4,uuid4()),purchase.context.request_id,1000000,"synthetic-return"))
        self.assertEqual(result["receipt"]["host_spending"]["cash"]["debt_after"],"1000000")
        self.assertEqual(store.holdings("protagonist")["cash_minor"],{"MRC":"3500"})
        result=store.advance_time(AdvanceTime(Context(self.identity,1,5,uuid4()),1440,"synthetic-authority"))
        self.assertEqual(result["receipt"]["host_daily"]["paid_minor"],"1000000")
        self.assertEqual(store.holdings("protagonist")["cash_minor"],{"MRC":"1003500"})

    def test_module_initialization_tycoon_iii_guided_mastery(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.scheduling import ScheduleActivity
        from tycoon_engine.progression import read
        from dataclasses import replace
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        study=ScheduleActivity(Context(self.identity,1,0,uuid4()),"guided_practice_business_finance","protagonist",0,60,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"not awakened"):
            store.schedule(study)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        store.schedule(replace(study,context=Context(self.identity,1,2,uuid4())))
        store.advance_time(AdvanceTime(Context(self.identity,1,3,uuid4()),60,"synthetic-authority"))
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(read(c,package,"protagonist",60)[0]["business_finance"],"710")
            self.assertEqual(read(c,package,"protagonist",60)[0]["INT"],"180")
        with self.assertRaises(StateError):
            store.schedule(replace(study,actor_id="npc.darren_voss",start=60,context=Context(self.identity,1,4,uuid4())))

    def test_module_initialization_dynamic_cultivation_method(self):
        from tycoon_engine.progression import RegisterDefinition,ApplyEffect
        from tycoon_engine.scheduling import ScheduleActivity
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        def register(revision,key,kind,**terms):
            return store.register_definition(RegisterDefinition(Context(self.identity,1,revision,uuid4()),
                key,kind,key,"Synthetic discovery",[],"fixture",**terms))
        register(0,"synthetic.path","resource")
        register(1,"synthetic.instruction","knowledge")
        register(2,"synthetic.practice","cultivation_method",continuous={
            "knowledge":"synthetic.instruction","rates":{"synthetic.path":"1/6"},
            "rate_policy":{"kind":"cultivation","definition":"WILL","outputs":["synthetic.path"]},
            "system_guided":False})
        with self.assertRaisesRegex(StateError,"not been acquired"):
            store.schedule(ScheduleActivity(Context(self.identity,1,3,uuid4()),
                "synthetic.practice","protagonist",0,60,"fixture"))
        register(3,"synthetic.learn","method",changes=[dict(definition="synthetic.instruction",action="grant")])
        store.apply_progression(ApplyEffect(Context(self.identity,1,4,uuid4()),"protagonist","synthetic.learn",uuid4(),"fixture"))
        fresh=CampaignStore(self.runtime,self.identity,package)
        fresh.schedule(ScheduleActivity(Context(self.identity,1,5,uuid4()),"synthetic.practice","protagonist",0,60,"fixture"))
        fresh.advance_time(AdvanceTime(Context(self.identity,1,6,uuid4()),60,"fixture"))
        self.assertEqual(fresh.character_view("protagonist")["base"]["synthetic.path"],"10")

    def test_module_initialization_cultivation_realm_consent(self):
        from tycoon_engine.progression import RegisterDefinition,ApplyEffect
        from tycoon_engine.advancement_rate import realm_terms
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        from tycoon_engine.host import AwakenHost
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","fixture")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"fixture"))
        def register(key,kind,**kw):
            revision=store.load()["revision"]
            return store.register_definition(RegisterDefinition(Context(self.identity,1,revision,uuid4()),
                key,kind,key,"Synthetic fixture",[],"fixture",**kw))
        def apply(key):
            return store.apply_progression(ApplyEffect(Context(self.identity,1,store.load()["revision"],uuid4()),
                "protagonist",key,uuid4(),"fixture"))
        for key in ("synthetic.realm","synthetic.stage","synthetic.capacity"):
            register(key,"resource")
        register("synthetic.knowledge","knowledge")
        register("synthetic.entry","cultivation_realm",realm=dict(index=1,refinement="cultivation_refinement",
            realm="synthetic.realm",stage="synthetic.stage",reserve="spiritual_reserve",
            capacity="synthetic.capacity",coefficient="1",knowledge="synthetic.knowledge"))
        register("synthetic.training","method",changes=[
            dict(definition="synthetic.knowledge",action="grant"),
            dict(definition="cultivation_refinement",action="delta",amount="101")])
        with self.assertRaises(StateError):
            store.breakthrough(ReserveBreakthrough(Context(self.identity,1,store.load()["revision"],uuid4()),
                "protagonist","synthetic.entry","fixture"))
        apply("synthetic.training")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        before=store.character_view("protagonist")["base"]
        self.assertEqual(before["synthetic.realm"],"0")
        with self.assertRaisesRegex(StateError,"reserved consent"):
            apply("synthetic.entry")
        store.breakthrough(ReserveBreakthrough(Context(self.identity,1,store.load()["revision"],uuid4()),
            "protagonist","synthetic.entry","fixture"))
        store.breakthrough(ResolveBreakthrough(Context(self.identity,1,store.load()["revision"],uuid4()),
            "protagonist","synthetic.entry","decline","fixture"))
        self.assertEqual(store.character_view("protagonist")["base"]["synthetic.realm"],"0")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        request=ResolveBreakthrough(Context(self.identity,1,store.load()["revision"],uuid4()),
            "protagonist","synthetic.entry","accept","fixture")
        result=store.breakthrough(request)
        self.assertEqual(store.breakthrough(request),result)
        self.assertEqual([r["xp_delta"] for r in result["receipt"]["host_earned"]["events"]],[25])
        self.assertEqual(store.host_view("protagonist")["xp"],"25")
        fresh=CampaignStore(self.runtime,self.identity,package)
        after=fresh.character_view("protagonist")["base"]
        self.assertEqual(after["synthetic.realm"],"1")
        self.assertEqual(after["synthetic.stage"],"1")
        self.assertEqual(after["cultivation_refinement"],"101")
        self.assertEqual(after["spiritual_reserve"],"10")
        self.assertEqual(after["synthetic.capacity"],"10")
        self.assertEqual(int(after["STR"]),int(before["STR"])+5)
        self.assertEqual(realm_terms(20),(100*10**19,5*3**19,10*10**19))
        from tycoon_engine.scheduling import ScheduleActivity
        register("synthetic.second","cultivation_realm",realm=dict(index=2,refinement="cultivation_refinement",
            realm="synthetic.realm",stage="synthetic.stage",reserve="spiritual_reserve",
            capacity="synthetic.capacity",coefficient="1",knowledge="synthetic.knowledge"))
        register("synthetic.practice","cultivation_method",continuous={
            "knowledge":"synthetic.knowledge","rates":{"cultivation_refinement":"100","spiritual_reserve":"-1"},
            "rate_policy":{"kind":"cultivation","definition":"WILL","outputs":["cultivation_refinement"]},
            "system_guided":False})
        store.schedule(ScheduleActivity(Context(self.identity,1,store.load()["revision"],uuid4()),
            "synthetic.practice","protagonist",0,20,"fixture"))
        advanced=store.advance_time(AdvanceTime(Context(self.identity,1,store.load()["revision"],uuid4()),20,"fixture"))
        values=store.character_view("protagonist")["base"]
        self.assertEqual(values["synthetic.realm"],"1")
        self.assertEqual(values["synthetic.stage"],"3")
        self.assertEqual([r["xp_delta"] for r in advanced["receipt"]["host_earned"]["events"]],[5,5])
        self.assertEqual(store.host_view("protagonist")["xp"],"35")
        self.assertEqual(values["cultivation_refinement"],"1001")
        self.assertEqual(values["spiritual_reserve"],"1")
        self.assertEqual(int(values["STR"]),int(after["STR"])+2)
        self.assertEqual(store.load()["tick"],20)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            activity=c.execute("SELECT halted,progress_n,progress_d FROM tycoon.activity WHERE id LIKE 'synthetic.practice:%'").fetchone()
            self.assertTrue(activity["halted"])
            self.assertEqual(activity["progress_n"],9*activity["progress_d"])
        register("synthetic.recover","cultivation_method",continuous={
            "knowledge":"synthetic.knowledge","rates":{"spiritual_reserve":"2/3"},
            "recovery_capacity":"synthetic.capacity"})
        store.schedule(ScheduleActivity(Context(self.identity,1,store.load()["revision"],uuid4()),
            "synthetic.recover","protagonist",20,30,"fixture"))
        store.advance_time(AdvanceTime(Context(self.identity,1,store.load()["revision"],uuid4()),50,"fixture"))
        values=store.character_view("protagonist")["base"]
        self.assertEqual(values["spiritual_reserve"],"10")
        self.assertEqual(values["cultivation_refinement"],"1001")
        self.assertEqual(store.load()["tick"],50)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            activity=c.execute("SELECT halted,progress_n,progress_d FROM tycoon.activity WHERE id LIKE 'synthetic.recover:%'").fetchone()
            self.assertTrue(activity["halted"])
            self.assertEqual(activity["progress_n"],14*activity["progress_d"])
        store.breakthrough(ReserveBreakthrough(Context(self.identity,1,store.load()["revision"],uuid4()),
            "protagonist","synthetic.second","fixture"))
        req=ResolveBreakthrough(Context(self.identity,1,store.load()["revision"],uuid4()),
            "protagonist","synthetic.second","accept","fixture")
        second=store.breakthrough(req)
        self.assertEqual(store.breakthrough(req),second)
        self.assertEqual(store.host_view("protagonist")["xp"],"60")
        register("synthetic.direct","method",changes=[
            dict(definition="synthetic.stage",action="floor",amount="5")])
        apply("synthetic.direct")
        self.assertEqual(store.host_view("protagonist")["xp"],"60")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            rows=c.execute("SELECT xp_delta FROM tycoon.system_earned_xp ORDER BY tick,ordinal").fetchall()
            self.assertEqual([r["xp_delta"] for r in rows],[25,5,5,25])

    def test_module_initialization_foundation_consent_and_refinement(self):
        from tycoon_engine.progression import RegisterDefinition,ApplyEffect
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        def ctx():
            return Context(self.identity,1,store.load()["revision"],uuid4())
        def register(key,kind,**kw):
            store.register_definition(RegisterDefinition(ctx(),key,kind,key,"Synthetic foundation fixture",[],"fixture",**kw))
        def apply(key):
            return store.apply_progression(ApplyEffect(ctx(),"protagonist",key,uuid4(),"fixture"))
        register("synthetic.foundation","knowledge")
        register("synthetic.foundation.state","resource")
        register("synthetic.material","resource")
        register("synthetic.acquire","method",changes=[
            dict(definition="synthetic.foundation",action="grant"),
            dict(definition="synthetic.material",action="delta",amount="4")])
        register("synthetic.integrate","foundation_transition",foundation={
            "owned":"synthetic.foundation","state":"synthetic.foundation.state","from":"0","to":"1",
            "requires":{"synthetic.material":"2"}},changes=[
            dict(definition="synthetic.material",action="delta",amount="-2"),
            dict(definition="STR",action="delta",amount="5")])
        with self.assertRaisesRegex(StateError,"prerequisites"):
            store.breakthrough(ReserveBreakthrough(ctx(),"protagonist","synthetic.integrate","fixture"))
        apply("synthetic.acquire")
        before=store.character_view("protagonist")["base"]
        self.assertEqual(before["synthetic.foundation.state"],"0")
        with self.assertRaisesRegex(StateError,"reserved consent"):
            apply("synthetic.integrate")
        store.breakthrough(ReserveBreakthrough(ctx(),"protagonist","synthetic.integrate","fixture"))
        store.breakthrough(ResolveBreakthrough(ctx(),"protagonist","synthetic.integrate","decline","fixture"))
        self.assertEqual(store.character_view("protagonist")["base"],before)
        req=ResolveBreakthrough(ctx(),"protagonist","synthetic.integrate","accept","fixture")
        result=store.breakthrough(req)
        self.assertEqual(store.breakthrough(req),result)
        after=store.character_view("protagonist")["base"]
        self.assertEqual(after["synthetic.foundation.state"],"1")
        self.assertEqual(after["synthetic.material"],"2")
        self.assertEqual(int(after["STR"]),int(before["STR"])+5)
        register("synthetic.refine","foundation_transition",foundation={
            "owned":"synthetic.foundation","state":"synthetic.foundation.state","from":"1","to":"2",
            "requires":{"synthetic.material":"2"}},changes=[
            dict(definition="synthetic.material",action="delta",amount="-2"),
            dict(definition="STR",action="delta",amount="3")])
        store.breakthrough(ReserveBreakthrough(ctx(),"protagonist","synthetic.refine","fixture"))
        store.breakthrough(ResolveBreakthrough(ctx(),"protagonist","synthetic.refine","accept","fixture"))
        fresh=CampaignStore(self.runtime,self.identity,package)
        after=fresh.character_view("protagonist")["base"]
        self.assertEqual(after["synthetic.foundation.state"],"2")
        self.assertEqual(after["synthetic.material"],"0")
        self.assertEqual(int(after["STR"]),int(before["STR"])+8)

    def test_module_initialization_cultivation_exact_guidance_and_cost(self):
        from tempfile import TemporaryDirectory
        import shutil
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.scheduling import ScheduleActivity
        from tycoon_engine.progression import read
        from tycoon_engine.advancement_rate import guided_multiplier
        from fractions import Fraction
        with TemporaryDirectory() as temp:
            root=Path(temp)/"package"
            shutil.copytree(ROOT/"campaign/package",root)
            path=root/"progression.json"
            data=json.loads(path.read_text())
            data["definitions"]["synthetic.cost"]={"kind":"resource","initial":"100","min":"0"}
            method={"rates":{"cultivation_refinement":"1/6","synthetic.cost":"-1/60"},
                    "rate_policy":{"kind":"cultivation","definition":"WILL","outputs":["cultivation_refinement"]}}
            data["methods"]["synthetic.cultivation"]=method
            data["methods"]["synthetic.guided_cultivation"]={**method,"system_guided":True}
            path.write_text(json.dumps(data))
            path=root/"time.json"
            data=json.loads(path.read_text())
            for key in ("synthetic.cultivation","synthetic.guided_cultivation"):
                data["activity_templates"][key]={"max_duration":60,"rate":"1","exclusive":True,"method":key}
            path.write_text(json.dumps(data))
            package=load_package(root)
            initialize_campaign(self.owner,self.identity,package,isolated_development=True)
            store=CampaignStore(self.runtime,self.identity,package)
            cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic evidence.","gm","fixture")
            store.record_fact(cause)
            store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"fixture"))
            store.schedule(ScheduleActivity(Context(self.identity,1,2,uuid4()),"synthetic.cultivation","protagonist",0,60,"fixture"))
            store.advance_time(AdvanceTime(Context(self.identity,1,3,uuid4()),60,"fixture"))
            store.schedule(ScheduleActivity(Context(self.identity,1,4,uuid4()),"synthetic.guided_cultivation","protagonist",60,60,"fixture"))
            store.advance_time(AdvanceTime(Context(self.identity,1,5,uuid4()),120,"fixture"))
            with psycopg.connect(self.owner,row_factory=dict_row) as c:
                values=read(c,package,"protagonist",120)[0]
                self.assertEqual(values["cultivation_refinement"],"30")
                self.assertEqual(values["synthetic.cost"],"98")
            self.assertEqual(guided_multiplier("cultivation",4,2),Fraction(43,10))

    def test_module_initialization_tycoon_iii_guided_mastery_after_composite_purchase(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.scheduling import ScheduleActivity
        from tycoon_engine.progression import read
        from tycoon_engine.composite import PurchaseAndAdvance
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        store.schedule(ScheduleActivity(Context(self.identity,1,2,uuid4()),"guided_practice_business_finance","protagonist",0,60,"synthetic-authority"))
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind) VALUES ('vendor','vendor','vendor','MRC','ordinary')")
        req=PurchaseAndAdvance(Context(self.identity,1,3,uuid4()),"protagonist.checking","vendor","MRC",1000000,"synthetic_purchase","synthetic-authority",60,None,"synthetic-independent-consideration")
        result=store.purchase_and_advance(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(store.host_view("protagonist")["level"],"2")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(read(c,package,"protagonist",60)[0]["business_finance"],"714")

    def synthetic_spec(self,award,effect,quantity="1",unit="grant"):
        return dict(name="Synthetic test award",category=award["category"],rarity=award["rarity"],
                    quantity=quantity,unit=unit,scope="Synthetic isolated test scope",
                    intrinsic_significance="Synthetic test calibration",conditions="none",duration="permanent",
                    ownership="host",compatibility="synthetic fixture",activation="automatic",access="immediate",
                    effect=effect)

    def test_module_initialization_tycoon_iii_specification_currency_and_replay(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward
        from dataclasses import replace
        from uuid import UUID
        package,store=self.initialize_draw_fixture("currency")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","synthetic-authority"))["receipt"]["award"]
        spec=self.synthetic_spec(award,dict(kind="currency",currency="MRC",amount_minor="250000"),"250000","MRC")
        req=SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",UUID(award["credit_id"]),spec,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"committed classification"):
            store.specify_host_award(replace(req,specification={**spec,"rarity":"wrong"}))
        result=store.specify_host_award(req)
        self.assertEqual(result["receipt"]["award_specification"]["delivery_status"],"delivered")
        self.assertEqual(store.holdings("protagonist")["cash_minor"],{"MRC":"10296500"})
        self.assertEqual(store.specify_host_award(req),result)
        self.assertEqual(store.host_pending_awards("protagonist")["awards"],[])
        self.assertEqual(len(store.host_inventory("protagonist")["awards"]),1)
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        with self.assertRaisesRegex(StateError,"already specified"):
            store.specify_host_award(replace(req,context=Context(self.identity,1,4,uuid4())))
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],3)

    def check_alternate_currency_award(self,pending):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward,CompleteHostAward
        from uuid import UUID
        package,store=self.initialize_draw_fixture("currency",alternate_currency=True)
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","fixture"))["receipt"]["award"]
        cid=UUID(award["credit_id"])
        spec=self.synthetic_spec(award,dict(kind="currency",currency="TEST",amount_minor="250"),"250","TEST")
        def accounts():
            with psycopg.connect(self.owner) as c:
                c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
                    VALUES ('test.issuer','issuer','issuer','TEST','issuance'),
                           ('test.host','protagonist','protagonist','TEST','ordinary')""")
        if not pending:
            accounts()
        req=SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",cid,spec,"fixture")
        result=store.specify_host_award(req)
        self.assertEqual(result["receipt"]["award_specification"]["delivery_status"],
                         "pending_adapter" if pending else "delivered")
        self.assertEqual(store.specify_host_award(req),result)
        if pending:
            completion=CompleteHostAward(Context(self.identity,1,4,uuid4()),"protagonist",cid,"fixture")
            with self.assertRaises(StateError):
                store.complete_host_award(completion)
            accounts()
            result=store.complete_host_award(completion)
            self.assertEqual(result["status"],"verified")
            self.assertEqual(store.complete_host_award(completion),result)
            with self.assertRaises(StateError):
                store.complete_host_award(CompleteHostAward(Context(self.identity,1,5,uuid4()),"protagonist",cid,"fixture"))
        fresh=CampaignStore(self.runtime,self.identity,package)
        row=fresh.host_inventory("protagonist")["awards"][0]
        self.assertEqual(row["delivery_status"],"delivered")
        self.assertEqual(row["specification"],spec)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT balance FROM tycoon.account WHERE id='test.host'").fetchone()["balance"],250)
            self.assertEqual(c.execute("SELECT balance FROM tycoon.account WHERE id='test.issuer'").fetchone()["balance"],-250)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],3)

    def test_module_initialization_alternate_currency_award_direct(self):
        self.check_alternate_currency_award(False)

    def test_module_initialization_alternate_currency_award_pending_completion(self):
        self.check_alternate_currency_award(True)

    def test_module_initialization_tycoon_iii_specification_mastery_preserves_superior_skill(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward
        from tycoon_engine.progression import read
        from uuid import UUID
        package,store=self.initialize_draw_fixture("skill_mastery")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","synthetic-authority"))["receipt"]["award"]
        spec=self.synthetic_spec(award,dict(kind="mastery_floor",definition_id="business_finance",points="500"))
        result=store.specify_host_award(SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",UUID(award["credit_id"]),spec,"synthetic-authority"))
        self.assertEqual(result["receipt"]["award_specification"]["delivery"]["after"],"650")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(read(c,package,"protagonist",0)[0]["business_finance"],"650")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")

    def test_module_initialization_tycoon_iii_pending_typed_award_completion(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward,CompleteHostAward
        from tycoon_engine.progression import RegisterDefinition
        from uuid import UUID
        package,store=self.initialize_draw_fixture("skill_mastery")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","fixture"))["receipt"]["award"]
        cid=UUID(award["credit_id"])
        spec=self.synthetic_spec(award,dict(kind="character_effect",changes=[
            dict(definition="synthetic.pending_skill",action="floor",amount="20")]))
        spec.update(ownership="host",activation="consent")
        pending=store.specify_host_award(SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",cid,spec,"fixture"))
        self.assertEqual(pending["receipt"]["award_specification"]["delivery_status"],"pending_adapter")
        with self.assertRaises(StateError):
            store.complete_host_award(CompleteHostAward(Context(self.identity,1,4,uuid4()),"protagonist",cid,"fixture"))
        store.register_definition(RegisterDefinition(Context(self.identity,1,4,uuid4()),
            "synthetic.pending_skill","skill","Synthetic skill","Synthetic discovery",[],"fixture"))
        with self.assertRaises(StateError):
            store.complete_host_award(CompleteHostAward(Context(self.identity,1,5,uuid4()),"protagonist",cid,"fixture"))
        req=CompleteHostAward(Context(self.identity,1,5,uuid4()),"protagonist",cid,"fixture","Synthetic explicit consent")
        result=store.complete_host_award(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(store.complete_host_award(req),result)
        fresh=CampaignStore(self.runtime,self.identity,package)
        self.assertEqual(fresh.character_view("protagonist")["base"]["synthetic.pending_skill"],"20")
        row=fresh.host_inventory("protagonist")["awards"][0]
        self.assertEqual(row["delivery_status"],"delivered")
        self.assertEqual(row["specification"],spec)
        with self.assertRaises(StateError):
            fresh.complete_host_award(CompleteHostAward(Context(self.identity,1,6,uuid4()),"protagonist",cid,"fixture"))

    def test_module_initialization_tycoon_iii_pending_mastery_completion(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward,CompleteHostAward
        from tycoon_engine.progression import RegisterDefinition
        from uuid import UUID
        package,store=self.initialize_draw_fixture("skill_mastery")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","fixture"))["receipt"]["award"]
        cid=UUID(award["credit_id"])
        spec=self.synthetic_spec(award,dict(kind="mastery_floor",definition_id="synthetic.new_mastery",points="30"))
        pending=store.specify_host_award(SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",cid,spec,"fixture"))
        self.assertEqual(pending["receipt"]["award_specification"]["delivery_status"],"pending_adapter")
        store.register_definition(RegisterDefinition(Context(self.identity,1,4,uuid4()),
            "synthetic.new_mastery","skill","Synthetic skill","Synthetic discovery",[],"fixture"))
        req=CompleteHostAward(Context(self.identity,1,5,uuid4()),"protagonist",cid,"fixture")
        result=store.complete_host_award(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(store.complete_host_award(req),result)
        self.assertEqual(store.character_view("protagonist")["base"]["synthetic.new_mastery"],"30")
        self.assertEqual(store.host_inventory("protagonist")["awards"][0]["specification"],spec)

    def test_module_initialization_tycoon_iii_asset_title_award(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward
        from uuid import UUID
        package,store=self.initialize_draw_fixture("equipment")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","fixture"))["receipt"]["award"]
        spec=self.synthetic_spec(award,dict(kind="asset_title",asset_category="equipment"))
        spec.update(ownership="host",activation="automatic")
        req=SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",UUID(award["credit_id"]),spec,"fixture")
        result=store.specify_host_award(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(store.specify_host_award(req),result)
        title=result["receipt"]["award_specification"]["delivery"]["asset"]
        self.assertEqual(title["owner_id"],"protagonist")
        self.assertIsNone(title["valuation_minor"])
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT * FROM tycoon.asset WHERE id=%s",(title["id"],)).fetchone(),title)

    def test_module_initialization_tycoon_iii_factual_entitlement(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward
        from uuid import UUID
        package,store=self.initialize_draw_fixture("knowledge")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","fixture"))["receipt"]["award"]
        spec=self.synthetic_spec(award,dict(kind="factual_entitlement",entitlement_type="knowledge",
            terms="Synthetic authoritative knowledge"))
        spec["ownership"]="host"
        req=SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",UUID(award["credit_id"]),spec,"fixture")
        result=store.specify_host_award(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(store.specify_host_award(req),result)
        row=store.host_inventory("protagonist")["awards"][0]
        self.assertEqual(row["delivery_status"],"delivered")
        self.assertEqual(row["delivery"]["exercise_status"],"not_exercised")
        self.assertEqual(row["specification"],spec)

    def test_module_initialization_tycoon_iii_specification_unsupported_preserves_entitlement(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward
        from uuid import UUID
        package,store=self.initialize_draw_fixture("cultivation_physique")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","synthetic-authority"))["receipt"]["award"]
        spec=self.synthetic_spec(award,dict(kind="pending_domain",domain="progression",definition="synthetic physique",magnitude="exact test entitlement",requirements="requires integration"))
        result=store.specify_host_award(SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",UUID(award["credit_id"]),spec,"synthetic-authority"))
        self.assertEqual(result["receipt"]["award_specification"]["delivery_status"],"pending_adapter")
        self.assertEqual(store.host_pending_awards("protagonist")["awards"],[])
        self.assertEqual(store.host_inventory("protagonist")["awards"][0]["delivery_status"],"pending_adapter")
        store.claim_credit(ClaimCredit(Context(self.identity,1,4,uuid4()),"protagonist","standard","synthetic-authority"))
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],1)

    def test_module_initialization_tycoon_iii_read_only_host_status(self):
        from tycoon_engine.host import AwakenHost
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        with self.assertRaisesRegex(StateError,"not awakened"):
            store.host_status("protagonist")
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        status=store.host_status("protagonist",2)
        self.assertEqual(status["revision"],2)
        self.assertEqual(status["holdings"]["cash_minor"],{"MRC":"10046500"})
        self.assertEqual(status["attributes"]["INT"]["base"],"180")
        self.assertEqual(status["skill_count"],6)
        self.assertTrue(status["skills_truncated"])
        self.assertTrue(status["daily_sign_in_available"])
        self.assertNotIn("generator",status)
        self.assertEqual(store.host_appraise_owned("protagonist.deposit")["valuation"]["amount_minor"],"105000")
        with self.assertRaisesRegex(StateError,"outside verified"):
            store.host_appraise_owned("unknown.asset")
        with self.assertRaises(StateError):
            store.host_status("npc.darren_voss")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.operation").fetchone()["n"],2)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],0)
        self.assertEqual(store.host_status("protagonist",2),status)

    def test_module_initialization_tycoon_iii_offer_checks_and_decisions(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.host_offers import RegisterOffer,DecideOffer,purpose,choices
        from tycoon_engine.rng import select
        from dataclasses import replace
        from uuid import UUID
        package=self.batch_day_fixture()
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        # Select a synthetic seed for a positive mission check on day one.
        with psycopg.connect(self.owner) as c:
            for n in range(10000):
                seed=n.to_bytes(32,"big")
                if select(seed,"system.offer.mission",0,purpose("protagonist",1,"mission"),choices("mission"))=="yes":
                    c.execute("UPDATE tycoon.rng_seed SET seed=%s",(seed,))
                    break
            else:
                self.fail("synthetic seed not found")
        req=AdvanceTime(Context(self.identity,1,2,uuid4()),1440,"synthetic-authority")
        result=store.advance_time(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(len(result["receipt"]["host_offer_checks"]),2)
        self.assertEqual(store.advance_time(req),result)
        rows=store.host_offers("protagonist",pending=True)["candidates"]
        mission=next(r for r in rows if r["kind"]=="mission")
        self.assertNotIn("host_offer_candidates",store.scene_context(visibility="player"))
        reg=RegisterOffer(Context(self.identity,1,3,uuid4()),"protagonist",UUID(mission["id"]),
            "synthetic-study","Reach a future defined mastery rank.","minor",
            {"kind":"skill_rank","definition_id":"business_finance","rank_id":"proficient"},None,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"future unachieved"):
            store.register_host_offer(replace(reg,predicate={**reg.predicate,"rank_id":"practitioner"}))
        result=store.register_host_offer(reg)
        self.assertEqual(result["receipt"]["host_offer"]["status"],"offered")
        self.assertEqual(store.register_host_offer(reg),result)
        self.assertEqual(store.host_offers("protagonist")["offers"][0]["objective_key"],"synthetic-study")
        self.assertFalse(any(r["id"]==mission["id"] for r in store.host_offers("protagonist",pending=True)["candidates"]))
        decision=DecideOffer(Context(self.identity,1,4,uuid4()),"protagonist",UUID(mission["id"]),"decline","synthetic-authority")
        result=store.decide_host_offer(decision)
        self.assertEqual(result["receipt"]["host_offer"]["status"],"declined")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],4)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw WHERE stream LIKE 'system.offer.%'").fetchone()["n"],2)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw WHERE stream LIKE 'system.draw.%'").fetchone()["n"],0)

    def test_module_initialization_tycoon_iii_offer_fallback(self):
        from tycoon_engine.host_offers import expected
        binding={"campaign_id":self.identity}
        rows=expected(binding,"protagonist",0,uuid4(),[1440*n for n in range(1,15)],0,lambda *args:"no")
        self.assertEqual([r["day_index"] for r in rows if r["forced"]],[7,14])
        self.assertEqual(len(rows),28)
        self.assertEqual([r["day_index"] for r in rows if r["candidate"]],[7,14])

    def test_module_initialization_tycoon_iii_automatic_mission_completion(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.host_offers import RegisterOffer,DecideOffer,purpose,choices
        from tycoon_engine.rng import select
        from tycoon_engine.scheduling import ScheduleActivity
        from uuid import UUID
        package=self.batch_day_fixture()
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind) VALUES ('vendor','vendor','vendor','MRC','ordinary')")
            for n in range(10000):
                seed=n.to_bytes(32,"big")
                if select(seed,"system.offer.mission",0,purpose("protagonist",1,"mission"),choices("mission"))=="yes":
                    c.execute("UPDATE tycoon.rng_seed SET seed=%s",(seed,))
                    break
            else:
                self.fail("synthetic seed not found")
        purchase=Payment(Context(self.identity,1,2,uuid4()),"purchase","protagonist.checking","vendor","MRC",500000,"synthetic_purchase","synthetic-authority",None,"synthetic-independent-consideration")
        store.settle_payment(purchase)
        store.advance_time(AdvanceTime(Context(self.identity,1,3,uuid4()),1440,"synthetic-authority"))
        mission=next(r for r in store.host_offers("protagonist",pending=True)["candidates"] if r["kind"]=="mission")
        reg=RegisterOffer(Context(self.identity,1,4,uuid4()),"protagonist",UUID(mission["id"]),
            "synthetic-study","Reach a future defined mastery rank.","moderate",
            {"kind":"skill_rank","definition_id":"business_finance","rank_id":"proficient"},2790,"synthetic-authority")
        store.register_host_offer(reg)
        store.decide_host_offer(DecideOffer(Context(self.identity,1,5,uuid4()),"protagonist",UUID(mission["id"]),"accept","synthetic-authority"))
        store.schedule(ScheduleActivity(Context(self.identity,1,6,uuid4()),"guided_practice_business_finance","protagonist",1440,1350,"synthetic-authority"))
        req=AdvanceTime(Context(self.identity,1,7,uuid4()),2880,"synthetic-authority")
        result=store.advance_time(req)
        self.assertEqual(result["status"],"verified")
        self.assertEqual([r["track"] for r in result["receipt"]["host_earned"]["events"]],["mastery","mission"])
        self.assertEqual([r["tick"] for r in result["receipt"]["host_earned"]["events"]],[2790,2790])
        self.assertEqual(store.host_view("protagonist")["xp"],"11")
        self.assertEqual(store.host_view("protagonist")["level"],"2")
        self.assertEqual(store.host_view("protagonist")["sp"],"131")
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],10)
        self.assertEqual(store.host_offers("protagonist")["offers"][0]["status"],"completed")
        self.assertEqual(result["receipt"]["host_daily"]["dividend_minor"],"2000000")
        self.assertEqual(store.advance_time(req),result)
        # A subsequent refund reconciles both independent and spending XP.
        refund=Refund(Context(self.identity,1,8,uuid4()),purchase.context.request_id,500000,"synthetic-return")
        store.settle_payment(refund)
        self.assertEqual(store.host_view("protagonist")["xp"],"6")
        self.assertEqual(store.host_view("protagonist")["level"],"2")

    def test_module_initialization_tycoon_iii_earned_achievement_once(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.scheduling import ScheduleActivity
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        self.assertEqual(store.host_status("protagonist")["achievements"]["achievements"],[])
        # Isolated fixture positioning only; no real character or reward.
        with psycopg.connect(self.owner) as c:
            c.execute("""UPDATE tycoon.character_value SET value='9999'
                WHERE actor_id='protagonist' AND definition_id IN ('business_finance','spreadsheet_analysis')""")
        store.schedule(ScheduleActivity(Context(self.identity,1,2,uuid4()),"guided_practice_business_finance","protagonist",0,1,"synthetic-authority"))
        req=AdvanceTime(Context(self.identity,1,3,uuid4()),1,"synthetic-authority")
        result=store.advance_time(req)
        self.assertEqual([r["track"] for r in result["receipt"]["host_earned"]["events"]],["mastery","achievement"])
        self.assertEqual(store.host_view("protagonist")["xp"],"3")
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],4)
        self.assertEqual(store.advance_time(req),result)
        self.assertEqual(len(store.host_status("protagonist")["achievements"]["achievements"]),1)
        store.schedule(ScheduleActivity(Context(self.identity,1,4,uuid4()),"guided_practice_spreadsheet_analysis","protagonist",1,1,"synthetic-authority"))
        result=store.advance_time(AdvanceTime(Context(self.identity,1,5,uuid4()),2,"synthetic-authority"))
        self.assertEqual([r["track"] for r in result["receipt"]["host_earned"]["events"]],["mastery"])
        self.assertEqual(store.host_view("protagonist")["xp"],"4")
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],4)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],0)

    def test_module_initialization_tycoon_iii_objective_expiry(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.host_offers import RegisterOffer,DecideOffer,purpose,choices
        from tycoon_engine.rng import select
        from tycoon_engine.scheduling import ScheduleActivity
        from uuid import UUID
        package=self.batch_day_fixture()
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        with psycopg.connect(self.owner) as c:
            for n in range(10000):
                seed=n.to_bytes(32,"big")
                if all(select(seed,"system.offer."+k,0,purpose("protagonist",1,k),choices(k))=="yes" for k in ("mission","opportunity")):
                    c.execute("UPDATE tycoon.rng_seed SET seed=%s",(seed,))
                    break
            else:
                self.fail("synthetic seed not found")
        store.advance_time(AdvanceTime(Context(self.identity,1,2,uuid4()),1440,"synthetic-authority"))
        candidates={r["kind"]:UUID(r["id"]) for r in store.host_offers("protagonist",pending=True)["candidates"]}
        for i,kind in enumerate(("mission","opportunity")):
            store.register_host_offer(RegisterOffer(Context(self.identity,1,3+i,uuid4()),"protagonist",candidates[kind],
                "synthetic-"+kind,"Future rank before deadline.","minor",
                {"kind":"skill_rank","definition_id":"business_finance","rank_id":"proficient"},1441,"synthetic-authority"))
        store.decide_host_offer(DecideOffer(Context(self.identity,1,5,uuid4()),"protagonist",candidates["mission"],"accept","synthetic-authority"))
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.character_value SET value='1998' WHERE actor_id='protagonist' AND definition_id='business_finance'")
        store.schedule(ScheduleActivity(Context(self.identity,1,6,uuid4()),"guided_practice_business_finance","protagonist",1440,2,"synthetic-authority"))
        req=AdvanceTime(Context(self.identity,1,7,uuid4()),1442,"synthetic-authority")
        result=store.advance_time(req)
        self.assertEqual([r["track"] for r in result["receipt"]["host_earned"]["events"]],["mastery"])
        self.assertEqual({r["previous_status"] for r in result["receipt"]["host_expired_offers"]},{"offered","active"})
        self.assertEqual({r["tick"] for r in result["receipt"]["host_expired_offers"]},{1442})
        self.assertEqual({r["status"] for r in store.host_offers("protagonist")["offers"]},{"expired"})
        self.assertEqual(store.host_view("protagonist")["xp"],"1")
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],4)
        self.assertEqual(store.advance_time(req),result)

    def test_module_initialization_tycoon_iii_contextual_offer_boundary(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.host_offers import RegisterOffer,DecideOffer,purpose,choices
        from tycoon_engine.rng import select
        from uuid import UUID
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        # Two independent positive checks at first boundary, no checks on day two.
        with psycopg.connect(self.owner) as c:
            for n in range(10000):
                seed=n.to_bytes(32,"big")
                if all(select(seed,"system.offer."+k,0,purpose("protagonist",1,k),choices(k))=="yes"
                       and select(seed,"system.offer."+k,1,purpose("protagonist",2,k),choices(k))=="no"
                       for k in ("mission","opportunity")):
                    c.execute("UPDATE tycoon.rng_seed SET seed=%s",(seed,))
                    break
            else:
                self.fail("synthetic seed not found")
        req=AdvanceTime(Context(self.identity,1,2,uuid4()),2880,"synthetic-authority")
        result=store.advance_time(req)
        pending=result["receipt"]["pending"]
        self.assertEqual(pending["kind"],"host_offer")
        self.assertEqual(result["receipt"]["tick"],1440)
        self.assertEqual(pending["target"],2880)
        self.assertIsNone(store.scene_context(visibility="player")["pending"])
        self.assertNotIn("host_offer_candidates",store.scene_context(visibility="player"))
        self.assertEqual(len(result["receipt"]["host_daily"]["days"]),1)
        self.assertEqual(store.advance_time(req),result)
        with self.assertRaisesRegex(StateError,"specify all"):
            store.advance_time(ResumeTime(Context(self.identity,1,3,uuid4()),pending["id"],"continue","synthetic-authority"))
        rows=store.host_offers("protagonist",pending=True)["candidates"]
        self.assertEqual(len(rows),2)
        with self.assertRaisesRegex(StateError,"resolve pending"):
            store.record_fact(RecordFact(Context(self.identity,1,3,uuid4()),"Unrelated fact.","gm","synthetic-authority"))
        for i,row in enumerate(rows):
            store.register_host_offer(RegisterOffer(Context(self.identity,1,3+i,uuid4()),"protagonist",
                UUID(row["id"]),"synthetic-"+row["kind"],"Future mastery objective.","minor",
                {"kind":"skill_rank","definition_id":"business_finance","rank_id":"proficient"},None,"synthetic-authority"))
            if i==0:
                with self.assertRaisesRegex(StateError,"specify all"):
                    store.advance_time(ResumeTime(Context(self.identity,1,4,uuid4()),pending["id"],"continue","synthetic-authority"))
        # Offers are voluntary; no acceptance needed to resume.
        res=store.advance_time(ResumeTime(Context(self.identity,1,5,uuid4()),pending["id"],"continue","synthetic-authority"))
        self.assertIsNone(res["receipt"]["pending"])
        self.assertEqual(res["receipt"]["tick"],2880)
        self.assertEqual({x["offered_tick"] for x in store.host_offers("protagonist")["offers"]},{1440})
        self.assertEqual({x["status"] for x in store.host_offers("protagonist")["offers"]},{"offered"})
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],5)
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw WHERE stream LIKE 'system.offer.%'").fetchone()["n"],4)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw WHERE stream LIKE 'system.draw.%'").fetchone()["n"],0)

    def test_module_initialization_tycoon_iii_contextual_fallback(self):
        from tycoon_engine.host import AwakenHost
        from tycoon_engine.host_offers import purpose,choices
        from tycoon_engine.rng import select
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        with psycopg.connect(self.owner) as c:
            for n in range(10000):
                seed=n.to_bytes(32,"big")
                if all(select(seed,"system.offer."+k,d-1,purpose("protagonist",d,k),choices(k))=="no"
                       for k in ("mission","opportunity") for d in range(1,8)):
                    c.execute("UPDATE tycoon.rng_seed SET seed=%s",(seed,))
                    break
            else:
                self.fail("synthetic seed not found")
        res=store.advance_time(AdvanceTime(Context(self.identity,1,2,uuid4()),11520,"synthetic-authority"))
        # The world check shares this boundary; world manifestation may take priority.
        self.assertEqual(res["receipt"]["tick"],10080)
        self.assertEqual([r["day_index"] for r in res["receipt"]["host_offer_checks"] if r["forced"]],[7])
        self.assertEqual(len(store.host_offers("protagonist",pending=True)["candidates"]),1)
        self.assertEqual(store.host_view("protagonist")["credits"]["standard"],10)

    def test_module_initialization_tycoon_iii_site_claim_retention(self):
        from tycoon_engine.host_sites import DiscoverSite,ClaimSite
        from tycoon_engine.host import AwakenHost
        from dataclasses import replace
        package=load_package(ROOT/"campaign/package")
        initialize_campaign(self.owner,self.identity,package,isolated_development=True)
        store=CampaignStore(self.runtime,self.identity,package)
        cause=RecordFact(Context(self.identity,1,0,uuid4()),"Synthetic opening evidence.","gm","synthetic-authority")
        store.record_fact(cause)
        store.awaken_host(AwakenHost(Context(self.identity,1,1,uuid4()),"protagonist",cause.context.request_id,"synthetic-authority"))
        self.assertEqual(store.host_status("protagonist")["available_site_claims"]["sites"],[])
        evidence=RecordFact(Context(self.identity,1,2,uuid4()),"Synthetic first actual site encounter.","player","synthetic-authority")
        store.record_fact(evidence)
        req=DiscoverSite(Context(self.identity,1,3,uuid4()),"protagonist","synthetic.canonical.site","Synthetic site",
                         "loc.veylan.halcyon_hq","meaningful","Synthetic independent significance",evidence.context.request_id,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"corroborated"):
            store.discover_host_site(replace(req,location_id="synthetic.absent.location"))
        with self.assertRaisesRegex(StateError,"verified current encounter"):
            store.discover_host_site(replace(req,evidence_id=cause.context.request_id))
        result=store.discover_host_site(req)
        self.assertEqual(store.discover_host_site(req),result)
        self.assertEqual(store.host_status("protagonist")["available_site_claims"]["sites"],
                         [{"site_id":"synthetic.canonical.site","name":"Synthetic site","discovered_tick":0}])
        with self.assertRaisesRegex(StateError,"already registered"):
            store.discover_host_site(replace(req,context=Context(self.identity,1,4,uuid4()),site_id="synthetic.alias"))
        before=store.host_view("protagonist")
        claim=ClaimSite(Context(self.identity,1,4,uuid4()),"protagonist","synthetic.canonical.site",True,"synthetic-authority")
        result=store.claim_host_site(claim)
        self.assertEqual(result["receipt"]["site_claim"]["credit_class"],"premium")
        self.assertEqual(store.host_view("protagonist")["credits"]["premium"],before["credits"]["premium"]+1)
        self.assertEqual(store.claim_host_site(claim),result)
        self.assertEqual(store.host_status("protagonist")["available_site_claims"]["sites"],[])
        with self.assertRaisesRegex(StateError,"already claimed"):
            store.claim_host_site(replace(claim,context=Context(self.identity,1,5,uuid4())))
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],0)

    def test_module_initialization_tycoon_iii_site_immediate_claim(self):
        from tycoon_engine.host_sites import DiscoverSite,ClaimSite
        package,store=self.initialize_draw_fixture(False)
        evidence=RecordFact(Context(self.identity,1,2,uuid4()),"Synthetic epochal first encounter.","player","synthetic-authority")
        store.record_fact(evidence)
        req=DiscoverSite(Context(self.identity,1,3,uuid4()),"protagonist","synthetic.epochal.site","Synthetic site",
                         "loc.veylan.halcyon_hq","epochal","Synthetic independent epochal significance",evidence.context.request_id,"synthetic-authority")
        store.discover_host_site(req)
        claim=ClaimSite(Context(self.identity,1,4,uuid4()),"protagonist","synthetic.epochal.site",False,"synthetic-authority")
        result=store.claim_host_site(claim)
        self.assertEqual(result["receipt"]["site_claim"]["credit_class"],"supreme")
        self.assertEqual(result["receipt"]["award"]["credit_id"],result["receipt"]["site_claim"]["credit_id"])
        self.assertEqual(store.host_view("protagonist")["credits"]["supreme"],0)
        self.assertEqual(store.claim_host_site(claim),result)
        self.assertEqual(store.host_status("protagonist")["available_site_claims"]["sites"],[])

    def test_module_initialization_tycoon_iii_physical_award_custody(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward
        from tycoon_engine.host_custody import MoveCustody
        from dataclasses import replace
        from uuid import UUID
        package,store=self.initialize_draw_fixture("equipment")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","synthetic-authority"))["receipt"]["award"]
        spec=self.synthetic_spec(award,dict(kind="physical_lot",condition="intact",nonliving=True),"3","units")
        spec.update(activation="manual",access="system_custody")
        req=SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",UUID(award["credit_id"]),spec,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"nonliving"):
            store.specify_host_award(replace(req,specification={**spec,"effect":{**spec["effect"],"nonliving":False}}))
        result=store.specify_host_award(req)
        lot=result["receipt"]["award_specification"]["delivery"]["lot"]
        aid=lot["asset_id"]
        self.assertEqual(lot["custody"],"system")
        self.assertEqual(lot["quantity"],"3")
        self.assertEqual(store.specify_host_award(req),result)
        self.assertEqual(store.holdings("protagonist")["unknown_valuation_count"],1)
        self.assertEqual(store.host_inventory("protagonist")["lots"][0]["asset_id"],aid)
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind,balance) VALUES ('buyer','buyer','buyer','MRC','ordinary',1000)")
        sale=Payment(Context(self.identity,1,4,uuid4()),"purchase","buyer","protagonist.checking","MRC",1000,"synthetic_sale","synthetic-authority",aid)
        with self.assertRaisesRegex(StateError,"retrieve"):
            store.settle_payment(sale)
        evidence=RecordFact(Context(self.identity,1,4,uuid4()),"Synthetic safe local placement.","player","synthetic-authority")
        store.record_fact(evidence)
        retrieve=MoveCustody(Context(self.identity,1,5,uuid4()),"protagonist",aid,"retrieve",evidence.context.request_id,"synthetic-authority")
        r=store.move_host_custody(retrieve)
        self.assertEqual(r["receipt"]["custody"]["custody"],"world")
        self.assertEqual(store.move_host_custody(retrieve),r)
        with self.assertRaisesRegex(StateError,"exclusive"):
            store.move_host_custody(replace(retrieve,context=Context(self.identity,1,6,uuid4())))
        with self.assertRaisesRegex(StateError,"already used"):
            store.move_host_custody(replace(retrieve,direction="deposit",context=Context(self.identity,1,6,uuid4())))
        evidence2=RecordFact(Context(self.identity,1,6,uuid4()),"Synthetic actual local possession.","player","synthetic-authority")
        store.record_fact(evidence2)
        deposit=replace(retrieve,direction="deposit",context=Context(self.identity,1,7,uuid4()),evidence_id=evidence2.context.request_id)
        self.assertEqual(store.move_host_custody(deposit)["receipt"]["custody"]["custody"],"system")
        self.assertEqual(store.holdings("protagonist")["unknown_valuation_count"],1)
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.system_physical_lot").fetchone()["n"],1)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.system_custody_event").fetchone()["n"],2)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],3)

    def test_module_initialization_tycoon_iii_resource_store_and_use(self):
        from tycoon_engine.host_resources import RegisterResource,BuyResource,UseResource
        from tycoon_engine.host_custody import MoveCustody
        from tycoon_engine.progression import read
        from dataclasses import replace
        package,store=self.initialize_draw_fixture(False)
        self.assertEqual(store.host_resource_catalog("protagonist")["resource_offers"],[])
        reg=RegisterResource(Context(self.identity,1,2,uuid4()),"protagonist","synthetic.resource",
            "Synthetic skill resource","uncommon","unit","business_finance","3/2","intact",
            "Deliberate compatible local use",False,"synthetic-authority")
        result=store.register_host_resource(reg)
        self.assertEqual(result["receipt"]["resource_offer"]["unit_price"],"30")
        self.assertEqual(store.register_host_resource(reg),result)
        known=store.host_resource_catalog("protagonist")["resource_offers"][0]
        req=BuyResource(Context(self.identity,1,3,uuid4()),"protagonist",known["id"],known["terms_digest"],2,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"changed resource"):
            store.buy_host_resource(replace(req,terms_digest="wrong"))
        with self.assertRaisesRegex(StateError,"insufficient"):
            store.buy_host_resource(replace(req,quantity=4))
        result=store.buy_host_resource(req)
        aid=result["receipt"]["resource_purchase"]["lot"]["asset_id"]
        self.assertEqual(store.buy_host_resource(req),result)
        self.assertEqual(store.host_view("protagonist")["sp"],"40")
        self.assertEqual(store.holdings("protagonist")["unknown_valuation_count"],1)
        ev=RecordFact(Context(self.identity,1,4,uuid4()),"Synthetic safe local resource placement.","player","synthetic-authority")
        store.record_fact(ev)
        use=UseResource(Context(self.identity,1,5,uuid4()),"protagonist",aid,1,ev.context.request_id,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"locally retrieved"):
            store.use_host_resource(use)
        store.move_host_custody(MoveCustody(Context(self.identity,1,5,uuid4()),"protagonist",aid,"retrieve",ev.context.request_id,"synthetic-authority"))
        with self.assertRaisesRegex(StateError,"already used"):
            store.use_host_resource(replace(use,context=Context(self.identity,1,6,uuid4())))
        ev2=RecordFact(Context(self.identity,1,6,uuid4()),"Synthetic deliberate compatible use.","player","synthetic-authority")
        store.record_fact(ev2)
        use=replace(use,context=Context(self.identity,1,7,uuid4()),evidence_id=ev2.context.request_id)
        with self.assertRaisesRegex(StateError,"sufficient"):
            store.use_host_resource(replace(use,quantity=3))
        result=store.use_host_resource(use)
        self.assertEqual(result["receipt"]["resource_use"]["lot"]["quantity"],"1")
        self.assertEqual(store.use_host_resource(use),result)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(read(c,package,"protagonist",0)[0]["business_finance"],"1303/2")
        ev3=RecordFact(Context(self.identity,1,8,uuid4()),"Synthetic second deliberate use.","player","synthetic-authority")
        store.record_fact(ev3)
        result=store.use_host_resource(replace(use,context=Context(self.identity,1,9,uuid4()),evidence_id=ev3.context.request_id))
        self.assertEqual(result["receipt"]["resource_use"]["lot"]["custody"],"consumed")
        self.assertEqual(store.host_inventory("protagonist")["lots"],[])
        self.assertEqual(store.holdings("protagonist")["unknown_valuation_count"],0)
        self.assertEqual(store.host_view("protagonist")["xp"],"0")
        self.assertEqual(store.host_view("protagonist")["sp"],"40")
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(read(c,package,"protagonist",0)[0]["business_finance"],"653")
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],0)

    def test_module_initialization_awarded_cultivation_resource_conversion(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward
        from tycoon_engine.host_resources import UseResource
        from tycoon_engine.host_custody import MoveCustody
        from tycoon_engine.progression import RegisterDefinition,ApplyEffect
        from uuid import UUID
        package,store=self.initialize_draw_fixture("cultivation_resource")
        def ctx():
            return Context(self.identity,1,store.load()["revision"],uuid4())
        award=store.claim_credit(ClaimCredit(ctx(),"protagonist","standard","fixture"))["receipt"]["award"]
        spec=self.synthetic_spec(award,dict(kind="physical_lot",condition="intact",nonliving=True,
            conversion=dict(definition_id="cultivation_refinement",units_per_item="7/3")),"3","units")
        spec.update(activation="manual",access="system_custody")
        result=store.specify_host_award(SpecifyHostAward(ctx(),"protagonist",UUID(award["credit_id"]),spec,"fixture"))
        aid=result["receipt"]["award_specification"]["delivery"]["lot"]["asset_id"]
        def register(key,kind,**kw):
            store.register_definition(RegisterDefinition(ctx(),key,kind,key,"Synthetic fixture",[],"fixture",**kw))
        register("synthetic.instruction","knowledge")
        register("synthetic.learn","method",changes=[dict(definition="synthetic.instruction",action="grant")])
        register("synthetic.convert","cultivation_method",continuous={
            "knowledge":"synthetic.instruction","rates":{"cultivation_refinement":"1/6"},
            "rate_policy":{"kind":"cultivation","definition":"WILL","outputs":["cultivation_refinement"]},
            "system_guided":False,"resource_yield":"1/2"})
        store.apply_progression(ApplyEffect(ctx(),"protagonist","synthetic.learn",uuid4(),"fixture"))
        ev=RecordFact(ctx(),"Synthetic local placement.","player","fixture")
        store.record_fact(ev)
        store.move_host_custody(MoveCustody(ctx(),"protagonist",aid,"retrieve",ev.context.request_id,"fixture"))
        ev=RecordFact(ctx(),"Synthetic compatible conversion.","player","fixture")
        store.record_fact(ev)
        use=UseResource(ctx(),"protagonist",aid,2,ev.context.request_id,"fixture","synthetic.convert")
        result=store.use_host_resource(use)
        self.assertEqual(result["receipt"]["resource_use"]["use"]["points_delta"],"7/3")
        self.assertEqual(result["receipt"]["resource_use"]["lot"]["quantity"],"1")
        self.assertEqual(store.use_host_resource(use),result)
        self.assertEqual(store.character_view("protagonist")["base"]["cultivation_refinement"],"7/3")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")

    def test_module_initialization_cultivation_resource_conversion(self):
        from tycoon_engine.host_resources import RegisterResource,BuyResource,UseResource
        from tycoon_engine.host_custody import MoveCustody
        from tycoon_engine.progression import RegisterDefinition,ApplyEffect
        from dataclasses import replace
        package,store=self.initialize_draw_fixture(False)
        def ctx():
            return Context(self.identity,1,store.load()["revision"],uuid4())
        def register(key,kind,**kw):
            store.register_definition(RegisterDefinition(ctx(),key,kind,key,"Synthetic fixture",[],"fixture",**kw))
        register("synthetic.instruction","knowledge")
        register("synthetic.learn","method",changes=[dict(definition="synthetic.instruction",action="grant")])
        register("synthetic.convert","cultivation_method",continuous={
            "knowledge":"synthetic.instruction","rates":{"cultivation_refinement":"1/6"},
            "rate_policy":{"kind":"cultivation","definition":"WILL","outputs":["cultivation_refinement"]},
            "system_guided":True,"resource_yield":"1/2"})
        reg=RegisterResource(ctx(),"protagonist","synthetic.elixir","Synthetic resource","common","unit",
            "cultivation_refinement","7/3","intact","Compatible use",False,"fixture")
        offer=store.register_host_resource(reg)["receipt"]["resource_offer"]
        lot=store.buy_host_resource(BuyResource(ctx(),"protagonist",offer["id"],offer["terms_digest"],2,"fixture"))["receipt"]["resource_purchase"]["lot"]
        aid=lot["asset_id"]
        ev=RecordFact(ctx(),"Synthetic local placement.","player","fixture")
        store.record_fact(ev)
        store.move_host_custody(MoveCustody(ctx(),"protagonist",aid,"retrieve",ev.context.request_id,"fixture"))
        ev=RecordFact(ctx(),"Synthetic compatible resource use.","player","fixture")
        store.record_fact(ev)
        use=UseResource(ctx(),"protagonist",aid,2,ev.context.request_id,"fixture","synthetic.convert")
        with self.assertRaisesRegex(StateError,"learned compatible"):
            store.use_host_resource(use)
        store.apply_progression(ApplyEffect(ctx(),"protagonist","synthetic.learn",uuid4(),"fixture"))
        use=replace(use,context=ctx())
        result=store.use_host_resource(use)
        self.assertEqual(result["receipt"]["resource_use"]["use"]["points_delta"],"14/3")
        self.assertEqual(result["receipt"]["resource_use"]["lot"]["custody"],"consumed")
        self.assertEqual(store.use_host_resource(use),result)
        self.assertEqual(store.character_view("protagonist")["base"]["cultivation_refinement"],"14/3")
        self.assertEqual(store.host_view("protagonist")["xp"],"0")

    def test_module_initialization_tycoon_iii_unique_resource_offer(self):
        from tycoon_engine.host_resources import RegisterResource,BuyResource
        from dataclasses import replace
        package,store=self.initialize_draw_fixture(False)
        reg=RegisterResource(Context(self.identity,1,2,uuid4()),"protagonist","synthetic.unique",
            "Synthetic unique resource","common","unit","business_finance","1","intact",
            "Deliberate compatible local use",True,"synthetic-authority")
        known=store.register_host_resource(reg)["receipt"]["resource_offer"]
        req=BuyResource(Context(self.identity,1,3,uuid4()),"protagonist",known["id"],known["terms_digest"],1,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"unique resource"):
            store.buy_host_resource(replace(req,quantity=2))
        store.buy_host_resource(req)
        self.assertEqual(store.host_resource_catalog("protagonist")["resource_offers"],[])
        with self.assertRaisesRegex(StateError,"unique resource"):
            store.buy_host_resource(replace(req,context=Context(self.identity,1,4,uuid4())))
        self.assertEqual(store.host_view("protagonist")["sp"],"90")

    def test_module_initialization_tycoon_iii_resource_actions_through_bound_interface(self):
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        from tycoon_engine.authority import bind_gm
        package,store=self.initialize_draw_fixture(False)
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.gm_grant(principal,db_role,campaign_id,allowed_kinds)
                VALUES ('synthetic-gm',%s,%s,%s)""",
                (self.role,self.identity,["register_host_resource","buy_host_resource","record_fact",
                 "move_host_custody","use_host_resource"]))
        gm=bind_gm(self.runtime,self.identity,package,verified_principal="synthetic-gm")
        async def run():
            async with Client(build_test_server(Gameplay(gm)),mode="legacy") as client:
                scene=await self.mcp_result(client,"load",{})
                ref=scene["next_context"]
                action=dict(kind="register_host_resource",actor_id="protagonist",
                    offer_id="synthetic.route",name="Synthetic resource",rarity="common",unit="unit",
                    skill_id="business_finance",points_per_unit="1",condition="intact",
                    requirements="Compatible deliberate use",unique_item=False,authority_ref="fixture")
                registered=await self.mcp_result(client,"system",{"ref":ref,"action":action})
                self.assertEqual(registered["status"],"verified")
                catalog=await self.mcp_result(client,"inspect",{"topic":"host_resource_catalog","subject":"protagonist"})
                offer=catalog["detail"]["resource_offers"][0]
                ref=registered["next_context"]
                bought=await self.mcp_result(client,"system",{"ref":ref,"action":dict(
                    kind="buy_host_resource",actor_id="protagonist",offer_id=offer["id"],
                    terms_digest=offer["terms_digest"],quantity=1,authority_ref="fixture")})
                self.assertEqual(bought["status"],"verified")
                inventory=await self.mcp_result(client,"inspect",{"topic":"host_inventory","subject":"protagonist"})
                aid=inventory["detail"]["lots"][0]["asset_id"]
                ref=bought["next_context"]
                placement=await self.mcp_result(client,"narrative",{"ref":ref,"action":dict(
                    kind="record_fact",fact="Synthetic local placement.",visibility="player",authority_ref="fixture")})
                self.assertEqual(placement["status"],"verified")
                retrieved=await self.mcp_result(client,"system",{"ref":placement["next_context"],"action":dict(
                    kind="move_host_custody",actor_id="protagonist",asset_id=aid,direction="retrieve",
                    evidence_id=ref["request_id"],authority_ref="fixture")})
                self.assertEqual(retrieved["status"],"verified")
                ref=retrieved["next_context"]
                evidence=await self.mcp_result(client,"narrative",{"ref":ref,"action":dict(
                    kind="record_fact",fact="Synthetic compatible use.",visibility="player",authority_ref="fixture")})
                self.assertEqual(evidence["status"],"verified")
                use_ref=evidence["next_context"]
                use=dict(kind="use_host_resource",actor_id="protagonist",asset_id=aid,quantity=1,
                         evidence_id=ref["request_id"],authority_ref="fixture")
                used=await self.mcp_result(client,"system",{"ref":use_ref,"action":use})
                self.assertEqual(used["status"],"verified")
                replay=await self.mcp_result(client,"system",{"ref":use_ref,"action":use})
                self.assertEqual(replay["outcome"],used["outcome"])
        asyncio.run(run())
        self.assertEqual(store.host_inventory("protagonist")["lots"],[])
        self.assertEqual(store.host_view("protagonist")["sp"],"90")

    def test_module_initialization_tycoon_iii_shared_direct_character_effect(self):
        from tycoon_engine.host_draw import ClaimCredit
        from tycoon_engine.host_specification import SpecifyHostAward
        from tycoon_engine.progression import read,snapshot
        from dataclasses import replace
        from uuid import UUID
        package,store=self.initialize_draw_fixture("general_talent")
        award=store.claim_credit(ClaimCredit(Context(self.identity,1,2,uuid4()),"protagonist","standard","fixture"))["receipt"]["award"]
        effect=dict(kind="character_effect",changes=[
            dict(action="delta",definition="INT",amount="7/2"),
            dict(action="floor",definition="business_finance",amount="500"),
            dict(action="modifier",definition="PER",amount="5",slot="synthetic.effect",duration=60)])
        spec=self.synthetic_spec(award,effect)
        req=SpecifyHostAward(Context(self.identity,1,3,uuid4()),"protagonist",UUID(award["credit_id"]),spec,"fixture")
        bad={**effect,"changes":[dict(action="delta",definition="INT",amount="-1")]}
        with self.assertRaisesRegex(StateError,"positive"):
            store.specify_host_award(replace(req,specification={**spec,"effect":bad}))
        result=store.specify_host_award(req)
        self.assertEqual(result["receipt"]["award_specification"]["delivery_status"],"delivered")
        self.assertEqual(store.specify_host_award(req),result)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            state=read(c,package,"protagonist",0)
            self.assertEqual(state[0]["INT"],"367/2")
            self.assertEqual(state[0]["business_finance"],"650")
            self.assertEqual(snapshot(package,state,0)["effective"]["PER"],"110")
            self.assertEqual(snapshot(package,state,60)["effective"]["PER"],"105")
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.rng_draw").fetchone()["n"],3)
        self.assertEqual(store.host_view("protagonist")["xp"],"0")

    def test_module_initialization_tycoon_iii_runtime_definition_and_award_route(self):
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        from tycoon_engine.authority import bind_gm
        package,store=self.initialize_draw_fixture("skill_mastery")
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.gm_grant(principal,db_role,campaign_id,allowed_kinds)
                VALUES ('synthetic-gm',%s,%s,%s)""",(self.role,self.identity,
                ["register_definition","register_character","claim_credit","specify_host_award","progression_effect"]))
        gm=bind_gm(self.runtime,self.identity,package,verified_principal="synthetic-gm")
        async def run():
            async with Client(build_test_server(Gameplay(gm)),mode="legacy") as client:
                scene=await self.mcp_result(client,"load",{})
                ref=scene["next_context"]
                action=dict(kind="register_definition",definition_id="synthetic.novel_skill",definition_kind="skill",
                    name="Synthetic skill",description="Synthetic discovery.",ranks=[dict(id="initial",at="1")],authority_ref="fixture")
                reg=await self.mcp_result(client,"character",{"ref":ref,"action":action})
                self.assertEqual(reg["status"],"verified")
                self.assertEqual(reg["outcome"]["definition"]["id"],"synthetic.novel_skill")
                replay=await self.mcp_result(client,"character",{"ref":ref,"action":action})
                self.assertEqual(replay["outcome"],reg["outcome"])
                duplicate=await self.mcp_result(client,"character",{"ref":reg["next_context"],"action":action})
                self.assertNotEqual(duplicate["status"],"verified")
                self.assertNotIn("synthetic.novel_skill",store.host_status("protagonist")["skills"])
                with psycopg.connect(self.owner) as c:
                    self.assertEqual(c.execute("SELECT count(*) FROM tycoon.character_value WHERE definition_id='synthetic.novel_skill'").fetchone()[0],0)
                result=await self.mcp_result(client,"character",{"ref":reg["next_context"],"action":dict(
                    kind="register_character",actor_id="synthetic.actor",name="Synthetic actor",
                    values={"INT":"110"},authority_ref="fixture")})
                self.assertEqual(result["status"],"verified")
                self.assertEqual(store.character_view("synthetic.actor")["base"]["INT"],"110")
                method=await self.mcp_result(client,"character",{"ref":result["next_context"],"action":dict(
                    kind="register_definition",definition_id="synthetic.method",definition_kind="method",
                    name="Synthetic method",description="Synthetic training",authority_ref="fixture",
                    changes=[dict(definition="synthetic.novel_skill",action="delta",amount="2")])})
                self.assertEqual(method["status"],"verified")
                self.assertEqual(method["outcome"]["definition"]["kind"],"method")
                applied=await self.mcp_result(client,"character",{"ref":method["next_context"],"action":dict(
                    kind="progression",actor_id="synthetic.actor",effect_id="synthetic.method",authority_ref="fixture")})
                self.assertEqual(applied["status"],"verified")
                self.assertEqual(store.character_view("synthetic.actor")["base"]["synthetic.novel_skill"],"2")
                selected=await self.mcp_result(client,"system",{"ref":applied["next_context"],"action":dict(
                    kind="claim_credit",actor_id="protagonist",credit_class="standard",authority_ref="fixture")})
                self.assertEqual(selected["status"],"verified")
                award=selected["outcome"]["award"]
                spec=self.synthetic_spec(award,dict(kind="mastery_floor",definition_id="synthetic.novel_skill",points="20"))
                delivered=await self.mcp_result(client,"system",{"ref":selected["next_context"],"action":dict(
                    kind="specify_host_award",actor_id="protagonist",credit_id=award["credit_id"],specification=spec,authority_ref="fixture")})
                self.assertEqual(delivered["status"],"verified")
                self.assertEqual(delivered["outcome"]["award_specification"]["delivery_status"],"delivered")
            # Fresh service: registry must be reconstructed from verified state.
            fresh=bind_gm(self.runtime,self.identity,package,verified_principal="synthetic-gm")
            self.assertEqual(fresh.character_view("protagonist")["base"]["synthetic.novel_skill"],"20")
            self.assertEqual(fresh.character_view("synthetic.actor")["base"]["synthetic.novel_skill"],"2")
            self.assertEqual(fresh.host_view("protagonist")["xp"],"0")
        asyncio.run(run())

    def cleanup_db(self):
        with psycopg.connect(ADMIN,autocommit=True) as c:
            c.execute(sql.SQL("DROP DATABASE IF EXISTS {}").format(sql.Identifier(self.db)))
            c.execute(sql.SQL("DROP ROLE IF EXISTS {}").format(sql.Identifier(self.role)))

    def request(self,revision=0,fact="Synthetic event",visibility="player",request_id=None):
        return RecordFact(Context(self.identity,1,revision,request_id or uuid4()),fact,visibility,"synthetic-authority")

    def test_verified_persistence_and_replay(self):
        r=self.request()
        result=self.store.record_fact(r)
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        v=fresh.load()
        self.assertEqual(result["status"],"verified")
        self.assertEqual((v["revision"],v["tick"],v["verification_pending"]),(1,0,False))
        self.assertEqual(v["facts"][0]["fact"],r.fact)
        self.assertEqual(fresh.record_fact(r),result)
        self.assertEqual(len(fresh.load()["facts"]),1)

    def test_stale_conflict_historical(self):
        r=self.request()
        self.store.record_fact(r)
        with self.assertRaisesRegex(StateError,"stale"):
            self.store.record_fact(self.request())
        with self.assertRaisesRegex(StateError,"identity conflict"):
            self.store.record_fact(self.request(fact="Different",request_id=r.context.request_id))
        self.store.record_fact(self.request(revision=1))
        self.assertEqual(self.store.record_fact(r)["status"],"historical")

    def test_crash_gate_and_reconcile(self):
        r=self.request()
        self.store._commit_fact(r)
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        self.assertTrue(fresh.load()["verification_pending"])
        self.assertEqual(fresh.load()["facts"],[])
        with self.assertRaisesRegex(StateError,"verification required"):
            fresh.record_fact(self.request(revision=1))
        self.assertEqual(fresh.verify(r.context.request_id)["status"],"verified")
        self.assertEqual(fresh.record_fact(r)["status"],"verified")

    def test_corruption_gate(self):
        r=self.request()
        self.store._commit_fact(r)
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.narrative_fact SET fact='Injected discrepancy'")
        with self.assertRaisesRegex(StateError,"verification failed"):
            self.store.verify(r.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_binding(self):
        with self.assertRaisesRegex(StateError,"binding mismatch"):
            CampaignStore(self.runtime,uuid4(),self.package).load()
        with self.assertRaisesRegex(StateError,"binding mismatch"):
            CampaignStore(self.runtime,self.identity,load_package(ROOT/"tests/fixtures/training")).load()

    def test_visibility_and_limit(self):
        self.store.record_fact(self.request(visibility="gm"))
        self.store.record_fact(self.request(revision=1))
        self.assertEqual(len(self.store.load(visibility="player")["facts"]),1)
        self.assertTrue(self.store.load(limit=1)["truncated"])

    def test_permissions(self):
        for statement in ["UPDATE tycoon.campaign SET generation=999","DELETE FROM tycoon.operation",
                          "CREATE TABLE tycoon.unapproved(id int)"]:
            with self.assertRaises(psycopg.errors.InsufficientPrivilege):
                with psycopg.connect(self.runtime) as c:
                    c.execute(statement)

    def test_rollback(self):
        with psycopg.connect(self.owner) as c:
            c.execute("""CREATE FUNCTION tycoon.fail_fact() RETURNS trigger LANGUAGE plpgsql
                         AS $$ BEGIN RAISE EXCEPTION 'synthetic failure'; END; $$""")
            c.execute("CREATE TRIGGER fail_fact BEFORE INSERT ON tycoon.narrative_fact FOR EACH ROW EXECUTE FUNCTION tycoon.fail_fact()")
        r=self.request()
        with self.assertRaises(psycopg.Error):
            self.store.record_fact(r)
        self.assertEqual(self.store.load()["revision"],0)
        self.assertFalse(self.store.load()["verification_pending"])
        with self.assertRaisesRegex(StateError,"unknown operation"):
            self.store.verify(r.context.request_id)

    def test_concurrent_revision(self):
        def attempt(r):
            try:
                return self.store.record_fact(r)["status"]
            except StateError:
                return "rejected"
        with ThreadPoolExecutor(2) as pool:
            outcomes=list(pool.map(attempt,[self.request(),self.request()]))
        self.assertCountEqual(outcomes,["verified","rejected"])
        self.assertEqual(self.store.load()["revision"],1)

    def seed_time(self):
        # Administrative fixture creation, not an exposed gameplay write path.
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.activity(id,start_tick,end_tick,exclusive_resources,rate_n,rate_d)
                VALUES ('work',0,20,ARRAY['actor'],1,3),('passive',0,20,ARRAY[]::text[],1,7)""")
            c.execute("INSERT INTO tycoon.appointment VALUES ('meeting',5,8,true,'upcoming')")
            c.execute("INSERT INTO tycoon.period VALUES ('pulse',4,'fixed',4)")

    def time_request(self,revision,target):
        return AdvanceTime(Context(self.identity,1,revision,uuid4()),target,"synthetic-authority")

    def test_time_persistence_continuation_and_replay(self):
        self.seed_time()
        request=self.time_request(0,12)
        result=self.store.advance_time(request)
        self.assertEqual((result["receipt"]["tick"],result["receipt"]["remaining"]),(5,7))
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        view=fresh.time_view()
        self.assertEqual(view["pending"]["appointment_id"],"meeting")
        self.assertEqual({a["id"]:a["progress"] for a in view["activities"]},
                         {"work":"5/3","passive":"5/7"})
        self.assertEqual(fresh.advance_time(request),result)
        with self.assertRaisesRegex(StateError,"pending"):
            fresh.record_fact(self.request(revision=1))
        with self.assertRaisesRegex(StateError,"pending"):
            fresh.advance_time(self.time_request(1,20))
        resume=ResumeTime(Context(self.identity,1,1,uuid4()),view["pending"]["id"],"start","synthetic-entry")
        end=fresh.advance_time(resume)
        self.assertEqual(end["receipt"]["tick"],12)
        self.assertEqual(end["receipt"]["remaining"],0)
        self.assertEqual(fresh.time_view()["appointments"][0]["status"],"completed")
        self.assertEqual(fresh.time_view()["activities"][1]["progress"],"4")
        self.assertEqual(fresh.advance_time(resume),end)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.time_occurrence").fetchone()[0],4)

    def test_time_interrupted_verification(self):
        self.seed_time()
        request=self.time_request(0,12)
        self.store._commit_time(request)
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        with self.assertRaisesRegex(StateError,"verification required"):
            fresh.time_view()
        self.assertEqual(fresh.verify(request.context.request_id)["status"],"verified")
        self.assertEqual(fresh.time_view()["tick"],5)

    def test_time_verification_detects_drift(self):
        self.seed_time()
        request=self.time_request(0,12)
        self.store._commit_time(request)
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.activity SET progress_n=0 WHERE id='work'")
        with self.assertRaisesRegex(StateError,"verification failed"):
            self.store.verify(request.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_time_noop_does_not_increment_revision(self):
        request=self.time_request(0,0)
        result=self.store.advance_time(request)
        self.assertEqual(result["receipt"]["revision"],0)
        self.assertEqual(self.store.advance_time(request),result)
        self.assertEqual(self.store.record_fact(self.request())["receipt"]["revision"],1)

    def test_time_rollback_on_due_failure(self):
        self.seed_time()
        with psycopg.connect(self.owner) as c:
            c.execute("""CREATE FUNCTION tycoon.fail_due() RETURNS trigger LANGUAGE plpgsql
                AS $$ BEGIN RAISE EXCEPTION 'synthetic failure'; END; $$""")
            c.execute("CREATE TRIGGER fail_due BEFORE INSERT ON tycoon.time_occurrence FOR EACH ROW EXECUTE FUNCTION tycoon.fail_due()")
        with self.assertRaises(psycopg.Error):
            self.store.advance_time(self.time_request(0,12))
        view=self.store.time_view()
        self.assertEqual((view["tick"],view["revision"],view["pending"]),(0,0,None))
        self.assertEqual(view["activities"][0]["progress"],"0")
        self.assertEqual(view["periods"][0]["next_tick"],4)

    def seed_economy(self):
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
               VALUES ('issue','world','world','CR','issuance'),
               ('player','hero','hero','CR','ordinary'),
               ('wallet','hero','hero','CR','ordinary'),
               ('seller','merchant','merchant','CR','ordinary')""")
            open_account(c,uuid4(),"issue","player","CR",10000)
            open_account(c,uuid4(),"issue","seller","CR",1000)
            c.execute("""INSERT INTO tycoon.asset(id,owner_id,name,category,valuation_currency,
                valuation_minor,valuation_tick,valuation_source)
                VALUES ('watch','merchant','Synthetic watch','personal','CR',2500,0,'fixture'),
                       ('jade','merchant','Synthetic jade','collectible',NULL,NULL,NULL,NULL)""")

    def seed_exchange(self):
        self.seed_economy()
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
                VALUES ('issue_alt','world','world','ALT','issuance'),
                ('player_alt','hero','hero','ALT','ordinary'),
                ('dealer_alt','merchant','merchant','ALT','ordinary')""")
            open_account(c,uuid4(),"issue_alt","dealer_alt","ALT",10000)

    def test_exchange_atomic_and_replay(self):
        from tycoon_engine.exchange import Exchange
        self.seed_exchange()
        request=Exchange(Context(self.identity,1,0,uuid4()),"player","seller","dealer_alt",
                         "player_alt","CR","ALT",1001,"5/2",3,2499,"fixture.quote.1",0,"synthetic-authority")
        result=self.store.exchange(request)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(result["receipt"]["exchange"]["received_minor"],"2499")
        self.assertEqual(result["receipt"]["exchange"]["fee_minor"],"3")
        self.assertEqual(self.store.exchange(request),result)
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"8999","ALT":"2499"})
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.settlement WHERE request_id=%s",
                                      (request.context.request_id,)).fetchone()["n"],2)
            self.assertEqual(c.execute("SELECT count(*) AS n FROM tycoon.spending_benefit").fetchone()["n"],0)
            self.assertTrue(all(r["total"]==0 for r in c.execute(
                "SELECT currency,sum(balance) AS total FROM tycoon.account GROUP BY currency").fetchall()))
        from dataclasses import replace
        with self.assertRaisesRegex(StateError,"already consumed"):
            self.store.exchange(replace(request,context=Context(self.identity,1,1,uuid4())))

    def test_exchange_rejects_unfunded_or_expired_quote(self):
        from tycoon_engine.exchange import Exchange
        from dataclasses import replace
        self.seed_exchange()
        request=Exchange(Context(self.identity,1,0,uuid4()),"player","seller","dealer_alt",
                         "player_alt","CR","ALT",10000,"2",0,0,"fixture.quote.2",0,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"reserves"):
            self.store.exchange(request)
        self.assertEqual(self.store.load()["revision"],0)
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000","ALT":"0"})
        self.store.advance_time(AdvanceTime(Context(self.identity,1,0,uuid4()),1,"synthetic-authority"))
        with self.assertRaisesRegex(StateError,"expired"):
            self.store.exchange(replace(request,context=Context(self.identity,1,1,uuid4()),amount_minor=100))

    def test_exchange_rejects_slippage_and_wrong_owner(self):
        from tycoon_engine.exchange import Exchange
        from dataclasses import replace
        self.seed_exchange()
        request=Exchange(Context(self.identity,1,0,uuid4()),"player","seller","dealer_alt",
                         "player_alt","CR","ALT",100,"2",1,200,"fixture.quote.3",0,"synthetic-authority")
        with self.assertRaisesRegex(StateError,"minimum"):
            self.store.exchange(request)
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.account SET owner_id='unrelated' WHERE id='player_alt'")
        with self.assertRaisesRegex(StateError,"ownership"):
            self.store.exchange(replace(request,minimum_minor=0))
        self.assertEqual(self.store.load()["revision"],0)

    def payment(self,revision,amount=2000,kind="purchase",recipient="seller",asset=None):
        return Payment(Context(self.identity,1,revision,uuid4()),kind,"player",recipient,
                       "CR",amount,"personal","synthetic-authority",asset)

    def test_runtime_economic_registration(self):
        from tycoon_engine.economy import RegisterEconomicEntity
        self.seed_economy()
        with psycopg.connect(self.owner) as c:
            c.execute(sql.SQL("GRANT INSERT ON tycoon.asset TO {}").format(sql.Identifier(self.role)))
        account=RegisterEconomicEntity(Context(self.identity,1,0,uuid4()),"account","new.vendor",
            "vendor","Vendor account","ordinary","fixture","CR","vendor")
        self.assertEqual(self.store.register_economic_entity(account)["status"],"verified")
        self.assertEqual(self.store.register_economic_entity(account)["status"],"verified")
        asset=RegisterEconomicEntity(Context(self.identity,1,1,uuid4()),"asset","new.item",
            "vendor","Synthetic item","equipment","fixture")
        self.assertEqual(self.store.register_economic_entity(asset)["status"],"verified")
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        result=fresh.settle_payment(self.payment(2,recipient="new.vendor",asset="new.item"))
        self.assertEqual(result["receipt"]["title_owner"],"hero")

    def test_economic_purchase_replay_and_holdings(self):
        self.seed_economy()
        request=self.payment(0,asset="watch")
        result=self.store.settle_payment(request)
        self.assertEqual(result["receipt"]["balances"],{"player":"8000","seller":"3000"})
        self.assertTrue(result["receipt"]["settlement"]["external"])
        self.assertEqual(result["receipt"]["title_owner"],"hero")
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        self.assertEqual(fresh.settle_payment(request),result)
        self.assertEqual(fresh.holdings("hero")["known_asset_value_minor"],{"CR":"2500"})
        self.assertEqual(fresh.holdings("merchant")["unknown_valuation_count"],1)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT sum(balance) FROM tycoon.account").fetchone()[0],0)
            self.assertEqual(c.execute("SELECT sum(delta) FROM tycoon.posting").fetchone()[0],0)

    def test_economic_internal_transfer_and_rejections(self):
        self.seed_economy()
        r=self.store.settle_payment(self.payment(0,kind="transfer",recipient="wallet"))
        self.assertFalse(r["receipt"]["settlement"]["external"])
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})
        with self.assertRaisesRegex(StateError,"insufficient"):
            self.store.settle_payment(self.payment(1,amount=9000))
        with self.assertRaisesRegex(StateError,"title"):
            self.store.settle_payment(self.payment(1,asset="unknown"))
        self.assertEqual(self.store.load()["revision"],1)

    def test_economic_partial_refund(self):
        self.seed_economy()
        purchase=self.payment(0)
        self.store.settle_payment(purchase)
        refund=Refund(Context(self.identity,1,1,uuid4()),purchase.context.request_id,750,"synthetic-return")
        result=self.store.settle_payment(refund)
        self.assertEqual(result["receipt"]["balances"],{"player":"8750","seller":"2250"})
        self.assertEqual(self.store.settle_payment(refund),result)
        with self.assertRaisesRegex(StateError,"exceeds"):
            self.store.settle_payment(Refund(Context(self.identity,1,2,uuid4()),
                purchase.context.request_id,1251,"synthetic-return"))
        self.assertEqual(self.store.load()["revision"],2)

    def test_economic_verification_detects_drift(self):
        self.seed_economy()
        request=self.payment(0,asset="watch")
        self.store._commit_payment(request)
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.asset SET owner_id='merchant' WHERE id='watch'")
        with self.assertRaisesRegex(StateError,"title verification failed"):
            self.store.verify(request.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_economic_rollback_on_posting_failure(self):
        self.seed_economy()
        with psycopg.connect(self.owner) as c:
            c.execute("""CREATE FUNCTION tycoon.fail_posting() RETURNS trigger LANGUAGE plpgsql
                AS $$ BEGIN RAISE EXCEPTION 'synthetic failure'; END; $$""")
            c.execute("CREATE TRIGGER fail_posting BEFORE INSERT ON tycoon.posting FOR EACH ROW EXECUTE FUNCTION tycoon.fail_posting()")
        with self.assertRaises(psycopg.Error):
            self.store.settle_payment(self.payment(0,asset="watch"))
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})
        self.assertEqual(self.store.holdings("hero")["known_asset_value_minor"],{})
        self.assertEqual(self.store.load()["revision"],0)

    def seed_enterprise(self,funded=True):
        self.seed_economy()
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
                VALUES ('company','company','hero','CR','ordinary'),
                       ('market','market','market','CR','ordinary')""")
            if funded:
                open_account(c,uuid4(),"issue","market","CR",10000)
            c.execute("""INSERT INTO tycoon.enterprise(id,cash_account,market_account,manager_id,
                mandate_ref,last_tick,revenue_n,revenue_d,cost_n,cost_d,distribution_n,distribution_d)
                VALUES ('firm','company','market','manager','approved-fixture',0,10,3,1,2,1,2)""")
            c.execute("INSERT INTO tycoon.equity VALUES ('firm','player',3,4),('firm','seller',1,4)")
            c.execute("INSERT INTO tycoon.period VALUES ('enterprise_close',4,'fixed',4)")

    def test_enterprise_close_and_replay(self):
        self.seed_enterprise()
        request=self.time_request(0,8)
        r=self.store.advance_time(request)
        self.assertEqual(r["receipt"]["enterprise"]["count"],2)
        self.assertEqual(r["receipt"]["enterprise"]["totals_minor"],
                         {"CR":{"revenue":"26","costs":"4","distributed":"10"}})
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10008"})
        self.assertEqual(self.store.holdings("company")["cash_minor"],{"CR":"12"})
        self.assertEqual(self.store.advance_time(request),r)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.enterprise_close").fetchone()[0],2)
            self.assertEqual(c.execute("SELECT sum(delta) FROM tycoon.posting").fetchone()[0],0)
            self.assertEqual(c.execute("SELECT revenue_remainder FROM tycoon.enterprise").fetchone()[0],"2/3")

    def test_enterprise_unfunded_rolls_back(self):
        self.seed_enterprise(funded=False)
        with self.assertRaisesRegex(StateError,"unfunded"):
            self.store.advance_time(self.time_request(0,8))
        self.assertEqual(self.store.time_view()["tick"],0)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.enterprise_close").fetchone()[0],0)

    def test_enterprise_verification_detects_drift(self):
        self.seed_enterprise()
        req=self.time_request(0,4)
        self.store._commit_time(req)
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.enterprise_close SET costs=0")
        with self.assertRaisesRegex(StateError,"enterprise verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_asset_full_return(self):
        self.seed_economy()
        purchase=self.payment(0,asset="watch")
        self.store.settle_payment(purchase)
        with self.assertRaisesRegex(StateError,"full title return"):
            self.store.settle_payment(Refund(Context(self.identity,1,1,uuid4()),
                purchase.context.request_id,1000,"return"))
        r=Refund(Context(self.identity,1,1,uuid4()),purchase.context.request_id,2000,"return")
        result=self.store.settle_payment(r)
        self.assertEqual(result["receipt"]["title_owner"],"merchant")
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})
        self.assertEqual(self.store.holdings("hero")["known_asset_value_minor"],{})
        self.assertEqual(self.store.settle_payment(r),result)

    def test_attributable_wealth_no_double_count(self):
        self.seed_enterprise()
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            c.execute("""UPDATE tycoon.enterprise SET valuation_currency='CR',
                valuation_minor=10001,valuation_tick=0,valuation_source='fixture'
                WHERE id='firm'""")
            open_account(c,uuid4(),"issue","company","CR",3000)
            c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
                VALUES ('alt_issue','world','world','ALT','issuance'),
                       ('alt_player','hero','hero','ALT','ordinary')""")
            open_account(c,uuid4(),"alt_issue","alt_player","ALT",900)
        hero=self.store.wealth("hero")
        self.assertEqual(hero["known_attributable_equity_minor"],{"CR":"30003/4"})
        self.assertEqual(hero["known_attributable_wealth_minor"],{"ALT":"900","CR":"70003/4"})
        self.assertEqual(hero["controlled_full_equity_value_reference_minor"],{"CR":"10001"})
        merchant=self.store.wealth("merchant")
        self.assertEqual(merchant["known_attributable_equity_minor"],{"CR":"10001/4"})
        self.assertEqual(merchant["unknown_direct_asset_count"],1)
        self.assertFalse(merchant["valuation_complete"])

    def test_unknown_equity_not_invented(self):
        self.seed_enterprise()
        r=self.store.wealth("hero")
        self.assertEqual(r["known_attributable_equity_minor"],{})
        self.assertEqual(r["unknown_equity_count"],1)
        self.assertFalse(r["valuation_complete"])

    def test_portfolio_workloads(self):
        # One operation at each scale against a real disposable database.
        # Grow a portfolio between closes using explicit administrative fixture setup.
        self.seed_economy()
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
                VALUES ('portfolio_market','market','market','CR','ordinary')""")
            open_account(c,uuid4(),"issue","portfolio_market","CR",10000000)
            c.execute("INSERT INTO tycoon.period VALUES ('enterprise_close',1,'fixed',1)")
        previous=0
        timings=[]
        for revision,n in enumerate((10,100,1000,10000)):
            with psycopg.connect(self.owner) as c:
                c.execute("""INSERT INTO tycoon.account(id,owner_id,control_id,currency,kind)
                    SELECT 'company_'||i,'company_'||i,'hero','CR','ordinary'
                    FROM generate_series(%s::integer,%s::integer) i""",(previous+1,n))
                c.execute("""INSERT INTO tycoon.enterprise(id,cash_account,market_account,
                    manager_id,mandate_ref,last_tick,revenue_n,revenue_d,cost_n,cost_d,
                    distribution_n,distribution_d)
                    SELECT 'firm_'||i,'company_'||i,'portfolio_market','manager','fixture',%s,10,1,2,1,1,2
                    FROM generate_series(%s::integer,%s::integer) i""",(revision,previous+1,n))
                c.execute("""INSERT INTO tycoon.equity
                    SELECT 'firm_'||i,'player',1,1 FROM generate_series(%s::integer,%s::integer) i""",(previous+1,n))
            request=self.time_request(revision,revision+1)
            started=perf_counter()
            result=self.store.advance_time(request)
            elapsed=perf_counter()-started
            self.assertEqual(result["receipt"]["enterprise"]["count"],n)
            self.assertEqual(result["receipt"]["enterprise"]["totals_minor"],
                {"CR":{"revenue":str(n*10),"costs":str(n*2),"distributed":str(n*4)}})
            self.assertEqual(self.store.advance_time(request),result)
            self.assertLess(len(json.dumps(result)),2000)
            timings.append({"enterprises":n,"seconds":round(elapsed,3)})
            previous=n
        print("PORTFOLIO_BENCHMARK "+json.dumps(timings),flush=True)

    def test_midperiod_equity_purchase(self):
        self.seed_enterprise()
        self.store.advance_time(self.time_request(0,3))
        req=EquityPurchase(Context(self.identity,1,1,uuid4()),"firm","player","seller","1/4",1000,"fixture")
        result=self.store.change_enterprise(req)
        self.assertEqual(result["receipt"]["enterprise"]["change"]["shares_after"],{"player":"1"})
        self.assertEqual(result["receipt"]["enterprise"]["totals_minor"],
                         {"CR":{"revenue":"10","costs":"1","distributed":"4"}})
        self.assertEqual(self.store.change_enterprise(req),result)
        close=self.store.advance_time(self.time_request(2,4))
        self.assertEqual(close["receipt"]["enterprise"]["totals_minor"],
                         {"CR":{"revenue":"3","costs":"1","distributed":"1"}})
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT start_tick,end_tick FROM tycoon.enterprise_close ORDER BY end_tick").fetchall(),[(0,3),(3,4)])
            self.assertEqual(c.execute("SELECT sum(delta) FROM tycoon.posting").fetchone()[0],0)

    def test_midperiod_rate_change(self):
        self.seed_enterprise()
        self.store.advance_time(self.time_request(0,3))
        req=RateChange(Context(self.identity,1,1,uuid4()),"firm","20","2","0","fixture")
        result=self.store.change_enterprise(req)
        self.assertEqual(result["receipt"]["enterprise"]["totals_minor"]["CR"]["revenue"],"10")
        close=self.store.advance_time(self.time_request(2,4))
        self.assertEqual(close["receipt"]["enterprise"]["totals_minor"],
                         {"CR":{"revenue":"20","costs":"2","distributed":"0"}})

    def test_equity_purchase_unfunded_rollback(self):
        self.seed_enterprise()
        self.store.advance_time(self.time_request(0,3))
        req=EquityPurchase(Context(self.identity,1,1,uuid4()),"firm","player","seller","1/4",99999,"fixture")
        with self.assertRaisesRegex(StateError,"insufficient acquisition"):
            self.store.change_enterprise(req)
        self.assertEqual(self.store.time_view()["revision"],1)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.enterprise_close").fetchone()[0],0)

    def seed_character(self,training=False):
        if training:
            # Rebind only the newly created, empty disposable fixture database.
            self.package=load_package(ROOT/"tests/fixtures/training")
            with psycopg.connect(self.owner) as c:
                c.execute("DELETE FROM tycoon.campaign")
            initialize_campaign(self.owner,self.identity,self.package)
            self.store=CampaignStore(self.runtime,self.identity,self.package)
        with psycopg.connect(self.owner,row_factory=dict_row) as c:
            initialize_character(c,self.package,"hero","Synthetic protagonist")

    def effect(self,revision,effect,source=None):
        return ApplyEffect(Context(self.identity,1,revision,uuid4()),"hero",effect,source or uuid4(),"fixture")

    def test_progression_distinct_configuration_and_rank(self):
        self.seed_character()
        req=self.effect(0,"practice")
        r=self.store.apply_progression(req)
        self.assertEqual(r["receipt"]["rank_changes"],
                         [{"definition":"negotiation","before":None,"after":"adept"}])
        self.assertEqual(self.store.character_view("hero")["base"],{"negotiation":"3","stamina":"3"})
        self.assertEqual(self.store.apply_progression(req),r)
        with self.assertRaisesRegex(StateError,"already applied"):
            self.store.apply_progression(self.effect(1,"practice",req.source_id))

    def test_progression_modifier_replacement_and_expiry(self):
        self.seed_character()
        self.store.apply_progression(self.effect(0,"boost"))
        self.assertEqual(self.store.character_view("hero")["effective"]["negotiation"],"2")
        self.store.advance_time(self.time_request(1,3))
        self.store.apply_progression(self.effect(2,"boost"))
        self.assertEqual(self.store.character_view("hero")["effective"]["negotiation"],"2")
        self.store.advance_time(self.time_request(3,5))
        self.assertEqual(self.store.character_view("hero")["effective"]["negotiation"],"2")
        self.store.advance_time(self.time_request(4,8))
        v=self.store.character_view("hero")
        self.assertEqual(v["effective"]["negotiation"],"1")
        self.assertEqual(v["base"]["negotiation"],"1")

    def test_progression_training_resources_and_knowledge(self):
        self.seed_character(training=True)
        self.store.apply_progression(self.effect(0,"practice"))
        self.store.apply_progression(self.effect(1,"practice"))
        v=self.store.character_view("hero")
        self.assertEqual(v["base"]["focus"],"15")
        self.assertEqual(v["base"]["energy"],"1")
        self.assertEqual(v["base"]["fatigue"],"1")
        with self.assertRaisesRegex(StateError,"configured range"):
            self.store.apply_progression(self.effect(2,"practice"))
        self.assertEqual(self.store.character_view("hero"),v)
        self.store.apply_progression(self.effect(2,"study"))
        self.store.apply_progression(self.effect(3,"unlock"))
        self.store.apply_progression(self.effect(4,"recover"))
        v=self.store.character_view("hero")
        self.assertEqual(v["knowledge"],["manual"])
        self.assertEqual(v["abilities"],["insight"])
        self.assertEqual(v["base"]["craft"],"0")
        self.assertEqual(v["base"]["fatigue"],"1/2")

    def test_progression_verification_drift(self):
        from tycoon_engine.progression import plan
        self.seed_character()
        req=self.effect(0,"practice")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.character_value SET value='99' WHERE definition_id='negotiation'")
        with self.assertRaisesRegex(StateError,"progression verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def seed_training_activities(self):
        self.seed_character()
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.activity(id,start_tick,end_tick,exclusive_resources,rate_n,rate_d)
                VALUES ('training_a',0,4,ARRAY['actor'],1,1),
                       ('training_b',4,8,ARRAY['actor'],1,1),
                       ('training_passive',0,6,ARRAY[]::text[],1,2)""")
            c.execute("""INSERT INTO tycoon.activity_progression VALUES
                ('training_a','hero','practice'),('training_b','hero','practice'),
                ('training_passive','hero','boost')""")

    def test_activity_progression_completion_and_replay(self):
        self.seed_training_activities()
        self.store.advance_time(self.time_request(0,2))
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"1")
        request=self.time_request(1,8)
        result=self.store.advance_time(request)
        self.assertEqual([r["tick"] for r in result["receipt"]["progression"]["applications"]],[4,6,8])
        self.assertEqual(self.store.character_view("hero")["base"],{"negotiation":"5","stamina":"2"})
        self.assertEqual(self.store.character_view("hero")["effective"]["negotiation"],"6")
        self.assertEqual(self.store.advance_time(request),result)
        self.store.advance_time(self.time_request(2,11))
        self.assertEqual(self.store.character_view("hero")["effective"]["negotiation"],"5")
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.progression_application").fetchone()[0],3)

    def test_activity_progression_resource_failure_rolls_back(self):
        self.seed_training_activities()
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.character_value SET value='1' WHERE definition_id='stamina'")
        with self.assertRaisesRegex(StateError,"configured range"):
            self.store.advance_time(self.time_request(0,8))
        self.assertEqual(self.store.time_view()["tick"],0)
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"1")

    def test_activity_progression_verification_detects_drift(self):
        self.seed_training_activities()
        request=self.time_request(0,8)
        self.store._commit_time(request)
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.character_value SET value='99' WHERE definition_id='negotiation'")
        with self.assertRaisesRegex(StateError,"activity progression verification failed"):
            self.store.verify(request.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_breakthrough_reserved_then_accepted(self):
        self.seed_character()
        with self.assertRaisesRegex(StateError,"prerequisites"):
            self.store.breakthrough(ReserveBreakthrough(Context(self.identity,1,0,uuid4()),"hero","mastery","fixture"))
        self.store.apply_progression(self.effect(0,"practice"))
        self.assertEqual(self.store.character_view("hero")["breakthroughs"],
                         [{"rule_id":"mastery","status":"eligible","eligible":True}])
        with self.assertRaisesRegex(StateError,"reserved consent"):
            self.store.apply_progression(self.effect(1,"advance"))
        offer=ReserveBreakthrough(Context(self.identity,1,1,uuid4()),"hero","mastery","fixture")
        result=self.store.breakthrough(offer)
        self.assertEqual(result["receipt"]["status"],"offered")
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        self.assertEqual(fresh.character_view("hero")["base"]["negotiation"],"3")
        self.assertEqual(fresh.breakthrough(offer),result)
        fresh.record_fact(self.request(revision=2))
        accept=ResolveBreakthrough(Context(self.identity,1,3,uuid4()),"hero","mastery","accept","fixture-consent")
        result=fresh.breakthrough(accept)
        self.assertEqual(result["receipt"]["status"],"accepted")
        self.assertEqual(fresh.character_view("hero")["base"]["negotiation"],"10")
        self.assertEqual(fresh.breakthrough(accept),result)
        with self.assertRaisesRegex(StateError,"no unresolved"):
            fresh.breakthrough(ResolveBreakthrough(Context(self.identity,1,4,uuid4()),"hero","mastery","accept","fixture"))

    def test_breakthrough_decline_does_not_apply(self):
        self.seed_character()
        self.store.apply_progression(self.effect(0,"practice"))
        self.store.breakthrough(ReserveBreakthrough(Context(self.identity,1,1,uuid4()),"hero","mastery","fixture"))
        self.store.breakthrough(ResolveBreakthrough(Context(self.identity,1,2,uuid4()),"hero","mastery","decline","fixture"))
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"3")
        self.assertEqual(self.store.character_view("hero")["breakthroughs"][0]["status"],"declined")
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.progression_application").fetchone()[0],1)

    def test_breakthrough_verification_detects_drift(self):
        from tycoon_engine.breakthrough import plan
        self.seed_character()
        self.store.apply_progression(self.effect(0,"practice"))
        req=ReserveBreakthrough(Context(self.identity,1,1,uuid4()),"hero","mastery","fixture")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("DELETE FROM tycoon.breakthrough")
        with self.assertRaisesRegex(StateError,"breakthrough verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def seed_continuous(self,method="training"):
        self.seed_character()
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.activity(id,start_tick,end_tick,rate_n,rate_d)
                VALUES ('continuous',0,10,1,1),('passive',0,10,1,1)""")
            c.execute("INSERT INTO tycoon.continuous_progression VALUES ('continuous','hero',%s)",(method,))

    def test_continuous_progression_threshold_and_depletion(self):
        self.seed_continuous()
        request=self.time_request(0,10)
        result=self.store.advance_time(request)
        self.assertEqual(result["receipt"]["tick"],6)
        self.assertEqual(result["receipt"]["pending"]["kind"],"resource_limit")
        self.assertEqual(result["receipt"]["remaining"],4)
        self.assertEqual(self.store.character_view("hero")["base"],{"negotiation":"5","stamina":"0"})
        self.assertEqual([i["end"] for i in result["receipt"]["progression"]["intervals"]],[4,6])
        self.assertEqual(self.store.advance_time(request),result)
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        resume=ResumeTime(Context(self.identity,1,1,uuid4()),result["receipt"]["pending"]["id"],
                          "continue","fixture")
        final=fresh.advance_time(resume)
        self.assertEqual(final["receipt"]["tick"],10)
        self.assertEqual(final["receipt"]["occurrences"],[{"kind":"activity_completed","source":"passive","tick":10}])
        acts={a["id"]:a for a in fresh.time_view()["activities"]}
        self.assertTrue(acts["continuous"]["halted"])
        self.assertEqual(acts["continuous"]["progress"],"6")
        self.assertEqual(acts["passive"]["progress"],"10")
        self.assertEqual(fresh.character_view("hero")["base"]["negotiation"],"5")

    def test_continuous_segmented_and_modifier_expiry(self):
        self.seed_continuous("study")
        self.store.apply_progression(self.effect(0,"temporary_focus"))
        self.store.advance_time(self.time_request(1,1))
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"3/2")
        self.store.advance_time(self.time_request(2,6))
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"3")
        self.assertEqual(self.store.character_view("hero")["effective"]["negotiation"],"3")

    def test_continuous_shared_resource_constraint(self):
        self.seed_continuous()
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.continuous_progression VALUES ('passive','hero','training')")
        result=self.store.advance_time(self.time_request(0,10))
        self.assertEqual(result["receipt"]["tick"],3)
        self.assertEqual(self.store.character_view("hero")["base"],{"negotiation":"5","stamina":"0"})
        self.assertEqual([e["source"] for e in result["receipt"]["occurrences"] if e["kind"]=="activity_halted"],
                         ["continuous","passive"])

    def test_fixed_reward_selection_and_activation(self):
        self.seed_character()
        req=self.effect(0,"fixed_practice")
        result=self.store.apply_progression(req)
        reward=result["receipt"]["rewards"][0]
        self.assertEqual(reward["status"],"pending_activation")
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"2")
        self.assertEqual(self.store.apply_progression(req),result)
        from uuid import UUID
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        self.assertEqual(fresh.reward_view("hero")["rewards"],[reward])
        activation=ActivateReward(Context(self.identity,1,1,uuid4()),UUID(reward["reward_id"]),"fixture-consent")
        delivered=fresh.activate_reward(activation)
        self.assertEqual(delivered["receipt"]["reward"]["status"],"delivered")
        self.assertEqual(fresh.character_view("hero")["base"]["negotiation"],"7")
        self.assertEqual(fresh.activate_reward(activation),delivered)
        with self.assertRaisesRegex(StateError,"not awaiting"):
            fresh.activate_reward(ActivateReward(Context(self.identity,1,2,uuid4()),activation.reward_id,"fixture"))
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT next_counter FROM tycoon.rng_stream").fetchone()[0],1)
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.rng_draw").fetchone()[0],1)

    def test_weighted_reward_atomic_rollback_and_replay(self):
        self.seed_character()
        with psycopg.connect(self.owner) as c:
            c.execute("""CREATE FUNCTION tycoon.fail_reward() RETURNS trigger LANGUAGE plpgsql
                AS $$ BEGIN RAISE EXCEPTION 'fixture failure'; END; $$""")
            c.execute("CREATE TRIGGER fail_reward BEFORE INSERT ON tycoon.reward FOR EACH ROW EXECUTE FUNCTION tycoon.fail_reward()")
        request=self.effect(0,"reward_practice")
        with self.assertRaises(psycopg.Error):
            self.store.apply_progression(request)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.rng_draw").fetchone()[0],0)
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.rng_stream").fetchone()[0],0)
            c.execute("DROP TRIGGER fail_reward ON tycoon.reward")
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"1")
        result=self.store.apply_progression(request)
        self.assertEqual(self.store.apply_progression(request),result)
        reward=result["receipt"]["rewards"][0]
        self.assertIn(reward["outcome_id"],("gain","mystery"))
        self.assertNotIn("choices",reward)
        self.assertNotIn("seed",reward)
        self.assertEqual(reward["status"],"pending_activation" if reward["outcome_id"]=="gain" else "pending_specification")

    def test_rng_verification_detects_cursor_drift(self):
        from tycoon_engine.progression import plan
        self.seed_character()
        req=self.effect(0,"fixed_practice")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.rng_stream SET next_counter=9")
        with self.assertRaisesRegex(StateError,"random cursor verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_automatic_reward_atomic_delivery(self):
        self.seed_character()
        request=self.effect(0,"automatic_practice")
        result=self.store.apply_progression(request)
        reward=result["receipt"]["rewards"][0]
        self.assertEqual(reward["status"],"delivered")
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"7")
        self.assertEqual(self.store.apply_progression(request),result)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.progression_application").fetchone()[0],2)
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.rng_draw").fetchone()[0],1)

    def test_creative_reward_frozen_specification_and_activation(self):
        from uuid import UUID
        self.seed_character()
        request=self.effect(0,"creative_practice")
        reward=self.store.apply_progression(request)["receipt"]["rewards"][0]
        identity=UUID(reward["reward_id"])
        self.assertEqual(reward["status"],"pending_specification")
        self.assertEqual(reward["constraints"],{"allowed_effects":["reward_gain"]})
        with self.assertRaisesRegex(StateError,"outside frozen constraints"):
            self.store.specify_reward(SpecifyReward(Context(self.identity,1,1,uuid4()),identity,
                "Fixture","Invalid effect","advance","fixture"))
        with self.assertRaisesRegex(StateError,"not awaiting"):
            self.store.activate_reward(ActivateReward(Context(self.identity,1,1,uuid4()),identity,"fixture"))
        self.store.record_fact(self.request(revision=1))
        req=SpecifyReward(Context(self.identity,1,2,uuid4()),identity,
            "Negotiator's insight","A configured improvement in negotiation.","reward_gain","fixture")
        result=self.store.specify_reward(req)
        self.assertEqual(result["receipt"]["reward"]["status"],"pending_activation")
        self.assertEqual(self.store.specify_reward(req),result)
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"2")
        with self.assertRaisesRegex(StateError,"not awaiting specification"):
            self.store.specify_reward(SpecifyReward(Context(self.identity,1,3,uuid4()),identity,
                "Replacement","Cannot replace accepted specification.","reward_gain","fixture"))
        self.store.activate_reward(ActivateReward(Context(self.identity,1,3,uuid4()),identity,"fixture-consent"))
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"7")
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.rng_draw").fetchone()[0],1)
            self.assertEqual(c.execute("SELECT next_counter FROM tycoon.rng_stream").fetchone()[0],1)

    def benefit_purchase(self,revision,amount=2000,recipient="seller",asset=None):
        return Payment(Context(self.identity,1,revision,uuid4()),"purchase","player",recipient,
                       "CR",amount,"eligible_fixture","fixture",asset)

    def test_spending_benefit_purchase_title_and_refund(self):
        self.seed_economy()
        request=self.benefit_purchase(0,asset="watch")
        r=self.store.settle_payment(request)
        self.assertEqual(r["receipt"]["benefit"]["delta_minor"],"666")
        self.assertEqual(r["receipt"]["title_owner"],"hero")
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"8666"})
        self.assertEqual(self.store.settle_payment(request),r)
        refund=Refund(Context(self.identity,1,1,uuid4()),request.context.request_id,2000,"fixture")
        r=self.store.settle_payment(refund)
        self.assertEqual(r["receipt"]["benefit"]["delta_minor"],"-666")
        self.assertEqual(r["receipt"]["title_owner"],"merchant")
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT sum(delta) FROM tycoon.posting").fetchone()[0],0)
            self.assertEqual(c.execute("SELECT sum(amount_minor) FROM tycoon.benefit_adjustment").fetchone()[0],0)

    def test_spending_benefit_partial_rounding_and_internal_exclusion(self):
        self.seed_economy()
        request=self.benefit_purchase(0,amount=10)
        self.store.settle_payment(request)
        for i,amount in enumerate((1,1,8),1):
            refund=Refund(Context(self.identity,1,i,uuid4()),request.context.request_id,amount,"fixture")
            r=self.store.settle_payment(refund)
            self.assertEqual(r["receipt"]["benefit"]["delta_minor"],("0","-1","-2")[i-1])
        r=self.store.settle_payment(self.benefit_purchase(4,amount=10,recipient="wallet"))
        self.assertNotIn("benefit",r["receipt"])
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})

    def test_spending_benefit_cannot_prefund_and_rolls_back(self):
        self.seed_economy()
        with self.assertRaisesRegex(StateError,"insufficient funds"):
            self.store.settle_payment(self.benefit_purchase(0,amount=11000))
        with psycopg.connect(self.owner) as c:
            c.execute("""CREATE FUNCTION tycoon.fail_benefit() RETURNS trigger LANGUAGE plpgsql
                AS $$ BEGIN RAISE EXCEPTION 'fixture failure'; END; $$""")
            c.execute("CREATE TRIGGER fail_benefit BEFORE INSERT ON tycoon.benefit_adjustment FOR EACH ROW EXECUTE FUNCTION tycoon.fail_benefit()")
        with self.assertRaises(psycopg.Error):
            self.store.settle_payment(self.benefit_purchase(0,asset="watch"))
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})
        self.assertEqual(self.store.holdings("hero")["known_asset_value_minor"],{})
        self.assertEqual(self.store.load()["revision"],0)

    def test_spending_benefit_verification_detects_drift(self):
        self.seed_economy()
        request=self.benefit_purchase(0)
        self.store._commit_payment(request)
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.benefit_adjustment SET amount_minor=665")
        with self.assertRaisesRegex(StateError,"spending benefit verification failed"):
            self.store.verify(request.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_mission_and_achievement_source_progress(self):
        self.seed_character()
        self.store.mission(MissionDecision(Context(self.identity,1,0,uuid4()),"hero","training_mission","offer","fixture"))
        self.store.apply_progression(self.effect(1,"mission_practice"))
        self.store.mission(MissionDecision(Context(self.identity,1,2,uuid4()),"hero","training_mission","accept","fixture-consent"))
        self.store.apply_progression(self.effect(3,"mission_practice"))
        request=self.effect(4,"mission_practice")
        result=self.store.apply_progression(request)
        self.assertEqual(len(result["receipt"]["milestone_progress"]["children"]),2)
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"19")
        self.assertEqual(self.store.apply_progression(request),result)
        self.store.apply_progression(self.effect(5,"mission_practice"))
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"20")
        rows={r["rule_id"]:r for r in self.store.milestone_view("hero")["milestones"]}
        self.assertEqual((rows["training_mission"]["progress"],rows["training_achievement"]["progress"]),(2,3))
        self.assertTrue(all(r["status"]=="completed" for r in rows.values()))

    def test_mission_activity_completion(self):
        self.seed_character()
        self.store.mission(MissionDecision(Context(self.identity,1,0,uuid4()),"hero","training_mission","offer","fixture"))
        self.store.mission(MissionDecision(Context(self.identity,1,1,uuid4()),"hero","training_mission","accept","fixture-consent"))
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.activity(id,start_tick,end_tick,rate_n,rate_d)
                VALUES ('delegate_a',0,2,1,1),('delegate_b',0,3,1,1)""")
            c.execute("""INSERT INTO tycoon.activity_progression VALUES
                ('delegate_a','hero','mission_practice'),('delegate_b','hero','mission_practice')""")
        request=self.time_request(2,5)
        r=self.store.advance_time(request)
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"8")
        self.assertEqual(r["receipt"]["milestone_progress"]["children"][0]["tick"],3)
        self.assertEqual(self.store.advance_time(request),r)

    def test_milestone_verification_detects_drift(self):
        from tycoon_engine.progression import plan
        self.seed_character()
        req=self.effect(0,"mission_practice")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.milestone SET progress=9")
        with self.assertRaisesRegex(StateError,"milestone verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_evolution_multiple_crossed_thresholds_and_replay(self):
        self.seed_character()
        req=self.effect(0,"evolution_practice")
        result=self.store.apply_progression(req)
        stages=result["receipt"]["milestone_progress"]["evolution"]
        self.assertEqual([s["stage_id"] for s in stages],["stage_one","stage_two"])
        self.assertEqual([s["points"] for s in stages],[5,5])
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"11")
        self.assertEqual(self.store.apply_progression(req),result)
        self.store.apply_progression(self.effect(1,"evolution_practice"))
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"12")
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        self.assertEqual(fresh.milestone_view("hero")["evolution"],
                         {"points":5,"stages":["stage_one","stage_two"],"next_threshold":7})
        r=fresh.apply_progression(self.effect(2,"later_practice"))
        self.assertEqual([s["stage_id"] for s in r["receipt"]["milestone_progress"]["evolution"]],["stage_three"])
        self.assertEqual(fresh.character_view("hero")["base"]["negotiation"],"20")
        self.assertEqual(fresh.milestone_view("hero")["evolution"],
                         {"points":7,"stages":["stage_one","stage_two","stage_three"],"next_threshold":None})

    def test_evolution_activity_boundaries(self):
        self.seed_character()
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.activity(id,start_tick,end_tick,rate_n,rate_d)
                VALUES ('evolution_a',0,2,1,1),('evolution_b',2,4,1,1)""")
            c.execute("""INSERT INTO tycoon.activity_progression VALUES
                ('evolution_a','hero','evolution_practice'),('evolution_b','hero','later_practice')""")
        req=self.time_request(0,6)
        result=self.store.advance_time(req)
        stages=result["receipt"]["milestone_progress"]["evolution"]
        self.assertEqual([s["tick"] for s in stages],[2,2,4])
        self.assertEqual(self.store.character_view("hero")["base"]["negotiation"],"19")
        self.assertEqual(self.store.advance_time(req),result)

    def test_evolution_verification_detects_drift(self):
        from tycoon_engine.progression import plan
        self.seed_character()
        req=self.effect(0,"evolution_practice")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("DELETE FROM tycoon.system_evolution WHERE stage_id='stage_one'")
        with self.assertRaisesRegex(StateError,"evolution verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def seed_world(self,belief=None,stage=0):
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.period VALUES ('world_check',2,'fixed',2)")
            c.execute("INSERT INTO tycoon.world_agenda VALUES ('search','broker','broker_search',0)")
            c.execute("""INSERT INTO tycoon.world_tension(id,actor_id,target_id,profile,grievance,stage)
                VALUES ('rival_contract','rival','hero','competition',5,%s)""",(stage,))
            if belief:
                c.execute("INSERT INTO tycoon.actor_belief VALUES ('rival','contract',%s,'fixture rumor')",(belief,))

    def test_runtime_world_actor_authorized_registration(self):
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        from tycoon_engine.authority import bind_gm
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.gm_grant(principal,db_role,campaign_id,allowed_kinds)
                VALUES ('synthetic-world-gm',%s,%s,%s)""",(self.role,self.identity,
                ["register_world_actor"]))
            c.execute("""INSERT INTO tycoon.gm_grant(principal,db_role,campaign_id,allowed_kinds)
                VALUES ('synthetic-read-gm',%s,%s,%s)""",(self.role,self.identity,
                ["record_fact"]))
        gm=bind_gm(self.runtime,self.identity,self.package,verified_principal="synthetic-world-gm")
        actor=dict(id="synthetic.new_actor",name="Synthetic actor",motive="Synthetic independent goal")
        action=dict(kind="register_world_actor",actor_id=actor["id"],
                    name=actor["name"],motive=actor["motive"],authority_ref="fixture")
        async def run():
            async with Client(build_test_server(Gameplay(gm)),mode="legacy") as client:
                scene=await self.mcp_result(client,"load",{})
                ref=scene["next_context"]
                result=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                self.assertEqual(result["status"],"verified")
                self.assertEqual(result["outcome"]["world_actor"],actor)
                replay=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                self.assertEqual(replay["outcome"],result["outcome"])
                duplicate=await self.mcp_result(client,"world",{"ref":result["next_context"],"action":action})
                self.assertEqual(duplicate["status"],"rejected")
                conflict=await self.mcp_result(client,"world",{"ref":ref,"action":{**action,"name":"Different"}})
                self.assertEqual(conflict["status"],"rejected")
        asyncio.run(run())
        fresh=bind_gm(self.runtime,self.identity,self.package,verified_principal="synthetic-world-gm")
        game=Gameplay(fresh)
        self.assertEqual(game.inspect("actor",actor["id"])["detail"]["motive"],actor["motive"])
        self.assertNotIn(actor["motive"],str(fresh.scene_context("player")))
        denied=Gameplay(bind_gm(self.runtime,self.identity,self.package,verified_principal="synthetic-read-gm"))
        result=denied.register_world_actor(denied.load()["next_context"],"synthetic.denied",
                                         "Denied actor","Synthetic motive","fixture")
        self.assertEqual(result["reason"],"authority_denied")
        self.assertEqual(fresh.load()["revision"],1)

    def test_runtime_world_agenda_authorized_registration(self):
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        from tycoon_engine.authority import bind_gm
        self.seed_world()
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.gm_grant(principal,db_role,campaign_id,allowed_kinds)
                VALUES ('synthetic-agenda-gm',%s,%s,%s)""",(self.role,self.identity,
                ["register_world_agenda","advance_time"]))
        gm=bind_gm(self.runtime,self.identity,self.package,verified_principal="synthetic-agenda-gm")
        action=dict(kind="register_world_agenda",agenda_id="synthetic.agenda",
                    actor_id="broker",profile="synthetic.novel_profile",authority_ref="fixture",
                    goal=3,increment=1,opportunity="Synthetic opportunity")
        async def run():
            async with Client(build_test_server(Gameplay(gm)),mode="legacy") as client:
                scene=await self.mcp_result(client,"load",{})
                ref=scene["next_context"]
                result=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                self.assertEqual(result["status"],"verified")
                self.assertEqual(result["outcome"]["world_agenda"]["progress"],0)
                replay=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                self.assertEqual(replay["outcome"],result["outcome"])
                duplicate=await self.mcp_result(client,"world",{"ref":result["next_context"],"action":action})
                self.assertEqual(duplicate["status"],"rejected")
                invalid=await self.mcp_result(client,"world",{"ref":result["next_context"],
                    "action":{**action,"agenda_id":"invalid","actor_id":"unknown"}})
                self.assertEqual(invalid["status"],"rejected")
        asyncio.run(run())
        fresh=bind_gm(self.runtime,self.identity,self.package,verified_principal="synthetic-agenda-gm")
        result=fresh.advance_time(self.time_request(1,6))
        agendas=result["receipt"]["world"]["agendas"]
        self.assertEqual(next(a for a in agendas if a["id"]=="synthetic.agenda")["completed_tick"],6)

    def test_runtime_world_tension_registration(self):
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        from tycoon_engine.authority import bind_gm
        self.seed_world()
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.gm_grant(principal,db_role,campaign_id,allowed_kinds)
                VALUES ('synthetic-tension-gm',%s,%s,%s)""",(self.role,self.identity,
                ["register_world_tension"]))
        gm=bind_gm(self.runtime,self.identity,self.package,verified_principal="synthetic-tension-gm")
        action=dict(kind="register_world_tension",tension_id="synthetic.tension",
                    actor_id="rival",target_id="hero",profile="synthetic.conflict",grievance=5,authority_ref="fixture",
                    conflict_profile={"max_stage":0,"outcomes":{"observe":{"weight":1,"stages":[0],"next_stage":0}}})
        async def run():
            async with Client(build_test_server(Gameplay(gm)),mode="legacy") as client:
                scene=await self.mcp_result(client,"load",{})
                ref=scene["next_context"]
                result=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                self.assertEqual(result["status"],"verified")
                self.assertEqual(result["outcome"]["world_tension"]["stage"],0)
                replay=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                self.assertEqual(replay["outcome"],result["outcome"])
                duplicate=await self.mcp_result(client,"world",{"ref":result["next_context"],"action":action})
                self.assertEqual(duplicate["status"],"rejected")
        asyncio.run(run())
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        result=fresh.advance_time(self.time_request(1,2))
        self.assertTrue(any(a["tension_id"]=="synthetic.tension" for a in result["receipt"]["world"]["checks"]))

    def test_runtime_world_retirement(self):
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        from tycoon_engine.authority import bind_gm
        self.seed_world()
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.gm_grant(principal,db_role,campaign_id,allowed_kinds)
                VALUES ('synthetic-retire-gm',%s,%s,%s)""",(self.role,self.identity,
                ["retire_world_record"]))
        gm=bind_gm(self.runtime,self.identity,self.package,verified_principal="synthetic-retire-gm")
        async def run():
            async with Client(build_test_server(Gameplay(gm)),mode="legacy") as client:
                ref=(await self.mcp_result(client,"load",{}))["next_context"]
                for kind,identity in (("agenda","search"),("tension","rival_contract")):
                    action=dict(kind="retire_world_record",record_type=kind,world_id=identity,
                                reason="Synthetic resolution",authority_ref="fixture")
                    result=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                    self.assertEqual(result["status"],"verified")
                    replay=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                    self.assertEqual(replay["status"],"verified")
                    ref=result["next_context"]
                    duplicate=await self.mcp_result(client,"world",{"ref":ref,"action":action})
                    self.assertEqual(duplicate["status"],"rejected")
        asyncio.run(run())
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        result=fresh.advance_time(self.time_request(2,6))
        self.assertEqual(result["receipt"]["world"],{"agendas":[],"checks":[]})
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT progress FROM tycoon.world_agenda").fetchone()[0],0)
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.world_tension").fetchone()[0],1)

    def test_world_independent_agenda_without_justified_conflict(self):
        self.seed_world()
        request=self.time_request(0,6)
        result=self.store.advance_time(request)
        world=result["receipt"]["world"]
        self.assertEqual([r["outcome"] for r in world["checks"]],["@none"]*3)
        self.assertEqual(world["agendas"][0]["completed_tick"],6)
        self.assertTrue(world["agendas"][0]["opportunity"])
        self.assertEqual(self.store.world_view("player")["directives"],[])
        self.assertEqual(self.store.advance_time(request),result)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.rng_draw").fetchone()[0],0)

    def test_world_directive_persistence_and_withdrawal(self):
        from uuid import UUID
        from tycoon_engine.world import ManifestDirective
        self.seed_world("believes threatened")
        request=self.time_request(0,6)
        result=self.store.advance_time(request)
        checks=result["receipt"]["world"]["checks"]
        self.assertEqual([r["outcome"] for r in checks],["escalate","@pending","@pending"])
        self.assertEqual(self.store.advance_time(request),result)
        self.assertEqual(self.store.world_view("player")["directives"],[])
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        self.assertEqual(len(fresh.world_view()["directives"]),1)
        manifestation=ManifestDirective(Context(self.identity,1,1,uuid4()),
            UUID(checks[0]["id"]),"The rival files a contract objection.","fixture")
        r=fresh.manifest_directive(manifestation)
        self.assertEqual(fresh.manifest_directive(manifestation),r)
        # Explicit administrative synthetic fact change, not yet a gameplay operation.
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.actor_belief SET belief='believes settled'")
        result=fresh.advance_time(self.time_request(2,8))
        self.assertEqual(result["receipt"]["world"]["checks"][0]["outcome"],"withdraw")
        self.assertEqual(len(fresh.world_view("player")["directives"]),1)
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT next_counter FROM tycoon.rng_stream WHERE stream='world.conflict'").fetchone()[0],2)

    def test_world_verification_detects_directive_drift(self):
        self.seed_world("believes threatened")
        req=self.time_request(0,2)
        self.store._commit_time(req)
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.world_check SET stage_after=0")
        with self.assertRaisesRegex(StateError,"world check verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_world_reactive_disclosure_and_private_truth(self):
        from tycoon_engine.world_development import WorldDevelopment
        self.seed_world()
        hidden=WorldDevelopment(Context(self.identity,1,0,uuid4()),"rival_contract",
            "The contract is under negotiation, unknown to the rival.","gm","fixture")
        self.assertFalse(self.store.world_development(hidden)["receipt"]["reactive_check"])
        self.assertEqual(self.store.load(visibility="player")["facts"],[])
        req=WorldDevelopment(Context(self.identity,1,1,uuid4()),"rival_contract",
            "The rival hears an inaccurate rumor.","gm","fixture","contract","believes threatened")
        r=self.store.world_development(req)
        self.assertEqual(r["receipt"]["world"]["checks"][0]["outcome"],"escalate")
        self.assertEqual(self.store.world_development(req),r)
        same=WorldDevelopment(Context(self.identity,1,2,uuid4()),"rival_contract",
            "The rumor is repeated.","gm","fixture","contract","believes threatened")
        self.assertFalse(self.store.world_development(same)["receipt"]["reactive_check"])
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT progress FROM tycoon.world_agenda").fetchone()[0],0)
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.rng_draw").fetchone()[0],1)

    def test_world_reactive_grievance_change_and_same_tick_guard(self):
        from tycoon_engine.world_development import WorldDevelopment
        self.seed_world("believes threatened")
        quiet=WorldDevelopment(Context(self.identity,1,0,uuid4()),"rival_contract",
            "A concession reduces grievance.","player","fixture",grievance=1)
        r=self.store.world_development(quiet)
        self.assertEqual(r["receipt"]["world"]["checks"][0]["outcome"],"@none")
        aggravated=WorldDevelopment(Context(self.identity,1,1,uuid4()),"rival_contract",
            "The rival disputes the concession.","player","fixture",grievance=5)
        self.assertFalse(self.store.world_development(aggravated)["receipt"]["reactive_check"])
        r=self.store.advance_time(self.time_request(2,2))
        self.assertEqual(r["receipt"]["world"]["checks"][0]["outcome"],"escalate")
        self.assertEqual(len(self.store.load(visibility="player")["facts"]),2)

    def test_world_disclosure_verification_detects_drift(self):
        from tycoon_engine.world_development import WorldDevelopment,plan
        self.seed_world()
        req=WorldDevelopment(Context(self.identity,1,0,uuid4()),"rival_contract",
            "The rival hears a rumor.","gm","fixture","contract","believes threatened")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.actor_belief SET provenance='altered'")
        with self.assertRaisesRegex(StateError,"world disclosure verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_world_blocking_directive_preserves_authorized_time(self):
        from uuid import UUID
        from tycoon_engine.world import ManifestDirective
        self.seed_world("believes threatened")
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.world_tension SET profile='immediate'")
            c.execute("INSERT INTO tycoon.activity(id,start_tick,end_tick,rate_n,rate_d) VALUES ('work',0,8,1,1)")
        req=self.time_request(0,8)
        result=self.store.advance_time(req)
        r=result["receipt"]
        self.assertEqual((r["tick"],r["remaining"]),(2,6))
        self.assertEqual(r["pending"]["kind"],"world")
        self.assertEqual(self.store.time_view()["activities"][0]["progress"],"2")
        self.assertEqual(self.store.advance_time(req),result)
        identity=UUID(r["world"]["checks"][0]["id"])
        with self.assertRaisesRegex(StateError,"requires manifestation"):
            self.store.advance_time(ResumeTime(Context(self.identity,1,1,uuid4()),r["pending"]["id"],"continue","fixture"))
        with self.assertRaisesRegex(StateError,"resolve pending"):
            self.store.record_fact(self.request(revision=1))
        manifest=ManifestDirective(Context(self.identity,1,1,uuid4()),identity,
                                  "The rival presents the demand; the player responds.","fixture")
        self.store.manifest_directive(manifest)
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        resume=ResumeTime(Context(self.identity,1,2,uuid4()),r["pending"]["id"],"continue","fixture")
        final=fresh.advance_time(resume)
        self.assertEqual(final["receipt"]["tick"],8)
        self.assertIsNone(final["receipt"]["pending"])
        self.assertEqual(fresh.time_view()["activities"][0]["progress"],"8")
        self.assertEqual(fresh.advance_time(resume),final)

    def test_world_blocking_at_exact_target(self):
        self.seed_world("believes threatened")
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.world_tension SET profile='immediate'")
        result=self.store.advance_time(self.time_request(0,2))
        self.assertEqual(result["receipt"]["remaining"],0)
        self.assertEqual(result["receipt"]["pending"]["kind"],"world")

    def test_world_reactive_blocking_before_time_advances(self):
        from tycoon_engine.world_development import WorldDevelopment
        self.seed_world()
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.world_tension SET profile='immediate'")
        self.store.world_development(WorldDevelopment(Context(self.identity,1,0,uuid4()),"rival_contract",
            "Rival hears a rumor.","gm","fixture","contract","believes threatened"))
        r=self.store.advance_time(self.time_request(1,8))["receipt"]
        self.assertEqual(r["tick"],0)
        self.assertEqual(r["pending"]["kind"],"world")
        self.assertEqual(r["occurrences"],[])

    def test_scene_fresh_session_relevance_and_visibility(self):
        from tycoon_engine.scene import SetScene,RecordThread
        req=SetScene(Context(self.identity,1,0,uuid4()),"office",("hero","rival"),"Discuss contract","fixture")
        self.store.update_scene(req)
        self.store.update_scene(RecordThread(Context(self.identity,1,1,uuid4()),"contract","office",
            ("rival",),"Visible negotiation","player","open","fixture"))
        self.store.update_scene(RecordThread(Context(self.identity,1,2,uuid4()),"remote","elsewhere",
            ("broker",),"Unrelated story","gm","open","fixture"))
        self.store.update_scene(RecordThread(Context(self.identity,1,3,uuid4()),"secret","office",
            ("rival",),"Hidden motive","gm","open","fixture"))
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        gm=fresh.scene_context()
        self.assertEqual(gm["location"],"office")
        self.assertEqual({r["id"] for r in gm["threads"]},{"contract","secret"})
        self.assertEqual(gm["actor_profiles"][1]["id"],"rival")
        player=fresh.scene_context("player")
        self.assertEqual([r["id"] for r in player["threads"]],["contract"])
        self.assertNotIn("actor_profiles",player)
        self.assertIsNone(player["scene_objective"])
        self.assertLess(len(json.dumps(gm)),5000)
        self.assertTrue(fresh.scene_context(limit=1)["threads_truncated"])

    def test_scene_schedule_excludes_entered_appointment(self):
        from tycoon_engine.scene import SetScene
        self.store.update_scene(SetScene(Context(self.identity,1,0,uuid4()),"office",("hero",),"Meet","fixture"))
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.appointment VALUES
                ('first',2,4,true,'upcoming'),('next',6,8,true,'upcoming')""")
        r=self.store.advance_time(self.time_request(1,8))["receipt"]
        self.assertEqual(self.store.scene_context()["next_today"]["id"],"first")
        self.store.advance_time(ResumeTime(Context(self.identity,1,2,uuid4()),r["pending"]["id"],"start","fixture"))
        scene=self.store.scene_context()
        self.assertEqual(scene["tick"],6)
        self.assertEqual(scene["next_today"]["id"],"next")
        self.assertEqual(scene["current_appointments"],[])
        self.assertEqual(scene["date_time"],"2030-01-01T00:06")

    def test_scene_required_directive_ignores_ordinary_limit(self):
        from tycoon_engine.scene import SetScene
        self.seed_world("believes threatened")
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.world_tension SET profile='immediate'")
        self.store.update_scene(SetScene(Context(self.identity,1,0,uuid4()),"office",("hero","rival"),"Work","fixture"))
        self.store.advance_time(self.time_request(1,8))
        fresh=CampaignStore(self.runtime,self.identity,self.package)
        gm=fresh.scene_context(limit=1)
        self.assertEqual(len(gm["required_directives"]),1)
        self.assertTrue(gm["required_directives"][0]["blocking"])
        player=fresh.scene_context("player",limit=1)
        self.assertEqual(player["pending"],{"kind":"world","tick":2})
        self.assertEqual(player["manifested_events"],[])
        self.assertNotIn("required_directives",player)

    def test_scene_verification_detects_anchor_drift(self):
        from tycoon_engine.scene import SetScene,plan
        req=SetScene(Context(self.identity,1,0,uuid4()),"office",("hero",),"Work","fixture")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.scene_anchor SET location='wrong'")
        with self.assertRaisesRegex(StateError,"scene continuity verification failed"):
            self.store.verify(req.context.request_id)
        with self.assertRaisesRegex(StateError,"verification required"):
            self.store.scene_context()

    def test_operation_context_verified_outcome_and_fresh_scene(self):
        from tycoon_engine.scene import SetScene
        self.seed_economy()
        self.store.update_scene(SetScene(Context(self.identity,1,0,uuid4()),"shop",("hero",),"Purchase","fixture"))
        req=self.benefit_purchase(1,amount=2000,asset="watch")
        self.store.settle_payment(req)
        result=self.store.operation_context(req.context.request_id)
        self.assertEqual(result["status"],"verified")
        self.assertEqual(result["outcome"]["benefit_delta_minor"],"666")
        self.assertEqual(result["outcome"]["title_owner"],"hero")
        self.assertEqual({r["account_id"]:r["delta"] for r in result["outcome"]["cash_changes"]},
                         {"issue":"-666","player":"-1334","seller":"2000"})
        self.assertEqual(result["scene"]["location"],"shop")
        self.store.advance_time(self.time_request(2,3))
        old=self.store.operation_context(req.context.request_id)
        self.assertEqual(old["status"],"historical")
        self.assertEqual(old["outcome"]["ending_tick"],0)
        self.assertEqual(old["scene"]["tick"],3)
        self.assertEqual(old["current_revision"],3)
        self.assertEqual(old["outcome"],result["outcome"])

    def test_scene_detail_targeted_capabilities_and_private_thread(self):
        from tycoon_engine.scene import RecordThread
        self.seed_character()
        self.store.apply_progression(self.effect(0,"practice"))
        req=RecordThread(Context(self.identity,1,1,uuid4()),"secret","office",("hero",),
                         "Hidden motive","gm","open","fixture")
        self.store.update_scene(req)
        actor=self.store.scene_detail("actor","hero")["detail"]
        self.assertEqual(actor["capabilities"]["base"]["negotiation"],"3")
        self.assertEqual(actor["capabilities"]["ranks"]["negotiation"],"adept")
        self.assertEqual(self.store.scene_detail("thread","secret")["detail"]["summary"],"Hidden motive")
        with self.assertRaisesRegex(StateError,"thread not available"):
            self.store.scene_detail("thread","secret","player")
        with self.assertRaisesRegex(StateError,"detail not available"):
            self.store.scene_detail("actor","hero","player")
        self.assertIn("Synthetic trade",self.store.scene_detail("topic","setting")["detail"]["text"])

    def test_operation_context_rejects_unverified_receipt(self):
        req=self.request()
        self.store._commit_fact(req)
        with self.assertRaisesRegex(StateError,"verification required"):
            self.store.operation_context(req.context.request_id)
        self.store.verify(req.context.request_id)
        result=self.store.operation_context(req.context.request_id)
        self.assertEqual(result["outcome"]["fact"],req.fact)
        self.assertEqual(result["outcome"]["opening_tick"],0)

    def test_gameplay_purchase_single_objective_and_replay(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_economy()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        result=game.purchase(ref,"player","seller","CR","20.00","eligible_fixture","fixture","watch")
        self.assertEqual(result["status"],"verified")
        self.assertEqual(result["outcome"]["benefit_delta_minor"],"666")
        self.assertEqual(result["outcome"]["title_owner"],"hero")
        self.assertEqual(result["next_context"]["revision"],1)
        fresh=Gameplay(CampaignStore(self.runtime,self.identity,self.package))
        self.assertEqual(fresh.status(ref["request_id"])["status"],"verified")
        replay=fresh.purchase(ref,"player","seller","CR","20.00","eligible_fixture","fixture","watch")
        self.assertEqual(replay["outcome"],result["outcome"])
        conflict=fresh.purchase(ref,"player","seller","CR","21.00","eligible_fixture","fixture","watch")
        self.assertEqual(conflict["reason"],"request_identity_conflict")
        self.assertEqual(self.store.load()["revision"],1)

    def test_gameplay_time_decision_and_stale_context(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_time()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        stale=game.load()["next_context"]
        r=game.advance(ref,12,"fixture")
        self.assertEqual(r["status"],"blocked")
        self.assertEqual(r["required_decision"]["choices"],["start"])
        self.assertEqual(r["scene"]["tick"],5)
        self.assertEqual(game.advance(stale,12,"fixture")["reason"],"stale_context")
        final=game.continue_time(r["next_context"],r["required_decision"]["id"],"start","fixture-consent")
        self.assertEqual(final["status"],"verified")
        self.assertEqual(final["scene"]["tick"],12)
        self.assertEqual(game.status(ref["request_id"])["status"],"historical")

    def test_gameplay_unverified_status_is_read_only(self):
        from tycoon_engine.gameplay import Gameplay
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        req=RecordFact(game._context(ref),"Verified later","player","fixture")
        self.store._commit_fact(req)
        self.assertEqual(game.status(ref["request_id"])["status"],"unverified")
        self.assertTrue(self.store.load()["verification_pending"])
        r=game.record_fact(ref,req.fact,req.visibility,req.authority_ref)
        self.assertEqual(r["status"],"verified")
        self.assertFalse(self.store.load()["verification_pending"])

    def test_gameplay_rejects_imprecise_money_without_mutation(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_economy()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        for amount in ("0.001","1e2","0",20.0):
            result=game.purchase(ref,"player","seller","CR",amount,"eligible_fixture","fixture")
            self.assertEqual(result["status"],"rejected")
        self.assertEqual(game.status(ref["request_id"])["status"],"not_found")
        self.assertEqual(self.store.load()["revision"],0)

    def test_gameplay_enterprise_objective_resolves_currency(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_enterprise()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        r=game.acquire_equity(ref,"firm","player","seller","1/4","5.00","fixture")
        self.assertEqual(r["status"],"verified")
        self.assertEqual(r["outcome"]["enterprise"]["change"]["shares_after"],{"player":"1"})
        self.assertEqual({a["account_id"]:a["delta"] for a in r["outcome"]["cash_changes"]},
                         {"player":"-500","seller":"500"})
        change=game.change_strategy(r["next_context"],"firm","5/2","1/2","1/4","fixture")
        self.assertEqual(change["status"],"verified")
        self.assertEqual(change["outcome"]["enterprise"]["change"]["rates_after"],
                         {"revenue":"5/2","cost":"1/2","distribution":"1/4"})
        self.assertEqual(game.inspect("wealth","hero")["status"],"verified")

    def test_gameplay_reward_and_breakthrough_objectives(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_character()
        game=Gameplay(self.store)
        r=game.progression(game.load()["next_context"],"hero","fixed_practice","fixture")
        reward=r["outcome"]["rewards"][0]
        r=game.activate_reward(r["next_context"],reward["reward_id"],"fixture-consent")
        self.assertEqual(r["outcome"]["reward"]["status"],"delivered")
        r=game.breakthrough(r["next_context"],"hero","mastery","offer","fixture")
        self.assertEqual(r["outcome"]["breakthrough"]["status"],"offered")
        r=game.breakthrough(r["next_context"],"hero","mastery","accept","fixture-consent")
        self.assertEqual(r["outcome"]["breakthrough"]["status"],"accepted")
        self.assertEqual(game.inspect("character","hero")["detail"]["base"]["negotiation"],"14")
        self.assertEqual(self.store.load()["revision"],4)

    def test_gameplay_world_and_thread_objectives(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_world()
        game=Gameplay(self.store)
        r=game.develop_world(game.load()["next_context"],"rival_contract",
            "Rival hears a rumor.","gm","fixture","contract","believes threatened")
        self.assertTrue(r["outcome"]["development"]["reactive_check"])
        r=game.record_thread(r["next_context"],"rivalry","office",["rival"],
            "Rival objects","gm","open","fixture")
        self.assertEqual(r["outcome"]["thread"]["id"],"rivalry")
        self.assertEqual(game.inspect("thread","rivalry")["detail"]["summary"],"Rival objects")
        self.assertEqual(self.store.load()["revision"],2)

    def test_gameplay_composite_purchase_and_enterprise_close(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_enterprise()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        r=game.purchase_and_advance(ref,"player","seller","CR","20.00","eligible_fixture",8,"fixture","watch")
        self.assertEqual(r["status"],"verified")
        self.assertEqual(r["outcome"]["purchase_completed"],True)
        self.assertEqual(r["outcome"]["title_owner"],"hero")
        self.assertEqual(r["outcome"]["benefit_delta_minor"],"666")
        self.assertEqual(r["outcome"]["ending_tick"],8)
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"8674"})
        self.assertEqual(r["outcome"]["enterprise"]["count"],2)
        self.assertEqual(self.store.load()["revision"],1)
        replay=game.purchase_and_advance(ref,"player","seller","CR","20.00","eligible_fixture",8,"fixture","watch")
        self.assertEqual(replay["outcome"],r["outcome"])
        refund=game.refund(r["next_context"],ref["request_id"],"CR","20.00","fixture")
        self.assertEqual(refund["status"],"verified")
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10008"})

    def test_gameplay_composite_purchase_and_interrupt(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_economy()
        self.seed_time()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        r=game.purchase_and_advance(ref,"player","seller","CR","20.00","eligible_fixture",12,"fixture","watch")
        self.assertEqual(r["status"],"blocked")
        self.assertTrue(r["outcome"]["purchase_completed"])
        self.assertEqual(r["scene"]["tick"],5)
        self.assertEqual(r["outcome"]["remaining"],7)
        final=game.continue_time(r["next_context"],r["required_decision"]["id"],"start","fixture-consent")
        self.assertEqual(final["status"],"verified")
        self.assertEqual(final["scene"]["tick"],12)
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"8666"})
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.settlement WHERE kind='purchase'").fetchone()[0],1)

    def test_gameplay_composite_unfunded_rolls_back(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_enterprise(funded=False)
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        r=game.purchase_and_advance(ref,"player","seller","CR","20.00","eligible_fixture",8,"fixture","watch")
        self.assertEqual(r["status"],"rejected")
        self.assertEqual(self.store.load()["revision"],0)
        self.assertEqual(self.store.time_view()["tick"],0)
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})
        self.assertEqual(game.status(ref["request_id"])["status"],"not_found")

    def test_gameplay_composite_opening_boundary_prevents_purchase(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_economy()
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.appointment VALUES ('immediate',0,2,true,'upcoming')")
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        r=game.purchase_and_advance(ref,"player","seller","CR","20.00","eligible_fixture",8,"fixture","watch")
        self.assertEqual(r["status"],"rejected")
        self.assertEqual(self.store.load()["revision"],0)
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})

    def test_gameplay_schedule_configured_activity_and_completion(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_character()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        r=game.schedule_activity(ref,"negotiation_practice","hero",0,4,"fixture")
        self.assertEqual(r["status"],"verified")
        self.assertEqual(r["scene"]["tick"],0)
        self.assertEqual(r["outcome"]["scheduled"]["completion_effect"],"practice")
        replay=game.schedule_activity(ref,"negotiation_practice","hero",0,4,"fixture")
        self.assertEqual(replay["outcome"],r["outcome"])
        rejected=game.schedule_activity(r["next_context"],"negotiation_practice","hero",1,4,"fixture")
        self.assertEqual(rejected["status"],"rejected")
        r=game.schedule_activity(r["next_context"],"passive_study","hero",0,4,"fixture")
        self.assertEqual(r["status"],"verified")
        r=game.advance(r["next_context"],4,"fixture")
        self.assertEqual(r["status"],"verified")
        self.assertEqual(self.store.character_view("hero")["base"],{"negotiation":"4","stamina":"3"})
        self.assertEqual(self.store.load()["revision"],3)

    def test_gameplay_schedule_appointment_and_interrupt(self):
        from tycoon_engine.gameplay import Gameplay
        game=Gameplay(self.store)
        r=game.schedule_appointment(game.load()["next_context"],"Meeting",2,3,True,"fixture")
        self.assertEqual(r["status"],"verified")
        identity=r["outcome"]["scheduled"]["id"]
        self.assertEqual(r["scene"]["next_today"]["id"],identity)
        rejected=game.schedule_appointment(r["next_context"],"Overlap",3,2,True,"fixture")
        self.assertEqual(rejected["status"],"rejected")
        r=game.advance(r["next_context"],7,"fixture")
        self.assertEqual(r["status"],"blocked")
        self.assertEqual(r["scene"]["tick"],2)
        self.assertEqual(r["required_decision"]["choices"],["start"])
        r=game.continue_time(r["next_context"],r["required_decision"]["id"],"start","fixture")
        self.assertEqual(r["status"],"verified")
        self.assertEqual(r["scene"]["tick"],7)

    def test_schedule_verification_detects_binding_drift(self):
        from tycoon_engine.scheduling import ScheduleActivity,plan
        self.seed_character()
        req=ScheduleActivity(Context(self.identity,1,0,uuid4()),"negotiation_practice","hero",0,4,"fixture")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.activity_progression SET effect_id='boost'")
        with self.assertRaisesRegex(StateError,"schedule binding verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    def test_gameplay_form_enterprise_and_autonomous_close(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_economy()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        r=game.form_enterprise(ref,"newfirm","player","seller","manager","20.00","10","2","1/2","fixture")
        self.assertEqual(r["status"],"verified")
        f=r["outcome"]["formation"]
        self.assertEqual(f["shares"],{"player":"1"})
        self.assertIsNone(f["valuation"])
        self.assertTrue(f["period_created"])
        self.assertEqual(f["balances"],{"player":"8000","enterprise:newfirm":"2000"})
        self.assertEqual(game.form_enterprise(ref,"newfirm","player","seller","manager","20.00","10","2","1/2","fixture")["outcome"],r["outcome"])
        r=game.advance(r["next_context"],4,"fixture")
        self.assertEqual(r["status"],"verified")
        self.assertEqual(r["outcome"]["enterprise"]["totals_minor"],
                         {"CR":{"revenue":"40","costs":"8","distributed":"16"}})
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"8016"})
        self.assertEqual(self.store.holdings("newfirm")["cash_minor"],{"CR":"2016"})
        self.assertEqual(self.store.wealth("hero")["unknown_equity_count"],1)

    def test_gameplay_form_enterprise_reuses_cadence_and_rejects_shortfall(self):
        from tycoon_engine.gameplay import Gameplay
        self.seed_enterprise()
        game=Gameplay(self.store)
        ref=game.load()["next_context"]
        bad=game.form_enterprise(ref,"newfirm","player","market","manager","1000.00","10","2","1/2","fixture")
        self.assertEqual(bad["status"],"rejected")
        self.assertEqual(self.store.load()["revision"],0)
        r=game.form_enterprise(ref,"newfirm","player","market","manager","10.00","10","2","1/2","fixture")
        self.assertEqual(r["status"],"verified")
        self.assertFalse(r["outcome"]["formation"]["period_created"])
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.period").fetchone()[0],1)
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.enterprise").fetchone()[0],2)

    def test_formation_verification_detects_ownership_drift(self):
        from tycoon_engine.formation import FormEnterprise,plan
        self.seed_economy()
        req=FormEnterprise(Context(self.identity,1,0,uuid4()),"newfirm","player","seller","manager",2000,"10","2","1/2","fixture")
        self.store._commit(req,lambda c,s:plan(c,s,req,self.package))
        with psycopg.connect(self.owner) as c:
            c.execute("UPDATE tycoon.account SET control_id='incorrect' WHERE id='enterprise:newfirm'")
        with self.assertRaisesRegex(StateError,"formation ownership verification failed"):
            self.store.verify(req.context.request_id)
        self.assertTrue(self.store.load()["verification_pending"])

    async def mcp_result(self,client,name,arguments):
        """Read the actual legacy MCP reply, including JSON text content.

        An absent structuredContent field is permitted by the protocol.
        An error, malformed payload or non-object response is not a pass.
        """
        result=await client.call_tool(name,arguments)
        self.assertFalse(result.is_error,str(result.content))
        data=result.structured_content
        if data is None:
            self.assertEqual(len(result.content),1)
            content=result.content[0]
            self.assertEqual(content.type,"text")
            data=json.loads(content.text)
        self.assertIsInstance(data,dict)
        return data

    def test_mcp_gameplay_purchase_replay_and_typed_contract(self):
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        self.seed_economy()
        server=build_test_server(Gameplay(self.store))
        async def run():
            async with Client(server,mode="legacy") as client:
                listing=await client.list_tools()
                tools={t.name:t for t in listing.tools}
                self.assertEqual(set(tools),{"load","inspect","operation_status","time","commerce",
                                             "enterprise","character","system","world","narrative"})
                # Read-only and mutation annotations reflect actual side effects.
                self.assertTrue(tools["load"].annotations.read_only_hint)
                self.assertFalse(tools["commerce"].annotations.read_only_hint)
                initial=await self.mcp_result(client,"load",{})
                ref=initial["next_context"]
                action={"kind":"purchase","payer":"player","recipient":"seller","currency":"CR",
                        "amount":"20.00","purpose":"eligible_fixture","authority_ref":"fixture","asset_id":"watch"}
                result=await self.mcp_result(client,"commerce",{"ref":ref,"action":action})
                self.assertEqual(result["status"],"verified")
                self.assertEqual(result["outcome"]["benefit_delta_minor"],"666")
                replay=await self.mcp_result(client,"commerce",{"ref":ref,"action":action})
                self.assertEqual(replay["outcome"],result["outcome"])
                status=await self.mcp_result(client,"operation_status",{"request_id":ref["request_id"]})
                self.assertEqual(status["status"],"verified")
                detail=await self.mcp_result(client,"inspect",{"topic":"holdings","subject":"hero"})
                self.assertEqual(detail["detail"]["cash_minor"],{"CR":"8666"})
        asyncio.run(run())
        self.assertEqual(self.store.load()["revision"],1)

    def test_mcp_time_decision_and_continuation(self):
        import asyncio
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        self.seed_time()
        async def run():
            async with Client(build_test_server(Gameplay(self.store)),mode="legacy") as client:
                ref=(await self.mcp_result(client,"load",{}))["next_context"]
                result=await self.mcp_result(client,"time",{"ref":ref,"action":{"kind":"advance","target":12,
                    "authority_ref":"fixture"}})
                self.assertEqual(result["status"],"blocked")
                final=await self.mcp_result(client,"time",{"ref":result["next_context"],
                    "action":{"kind":"continue","pending_id":result["required_decision"]["id"],
                              "decision":"start","authority_ref":"fixture-consent"}})
                self.assertEqual(final["scene"]["tick"],12)
                self.assertEqual(final["status"],"verified")
        asyncio.run(run())

    def test_mcp_typed_actions_reject_unknown_fields(self):
        from pydantic import ValidationError,TypeAdapter
        from tycoon_engine.mcp_adapter import CommerceAction,Reference
        adapter=TypeAdapter(CommerceAction)
        action={"kind":"purchase","payer":"player","recipient":"seller","currency":"CR",
                "amount":"20.00","purpose":"fixture","authority_ref":"fixture"}
        for invalid in ({**action,"amount":20.0},{**action,"sql":"SELECT 1"},
                        {**action,"kind":"arbitrary"}):
            with self.assertRaises(ValidationError):
                adapter.validate_python(invalid)
        with self.assertRaises(ValidationError):
            Reference.model_validate({"campaign_id":str(self.identity),"module_digest":self.package.digest,
                                      "generation":1,"revision":False,"request_id":str(uuid4())})
        self.assertEqual(self.store.load()["revision"],0)

    def bind_fixture_gm(self,principal="gm",kinds=("record_fact",)):
        from tycoon_engine.authority import bind_gm
        with psycopg.connect(self.owner) as c:
            c.execute("INSERT INTO tycoon.gm_grant(principal,db_role,campaign_id,allowed_kinds) VALUES (%s,%s,%s,%s)",
                      (principal,self.role,self.identity,list(kinds)))
        return bind_gm(self.runtime,self.identity,self.package,verified_principal=principal)

    def test_authorized_gm_scope_and_revocation(self):
        from tycoon_engine.authority import bind_gm
        from tycoon_engine.gameplay import Gameplay
        self.seed_economy()
        with self.assertRaisesRegex(StateError,"GM access denied"):
            bind_gm(self.runtime,self.identity,self.package,verified_principal="unregistered")
        store=self.bind_fixture_gm()
        game=Gameplay(store)
        ref=game.load()["next_context"]
        result=game.purchase(ref,"player","seller","CR","20.00","eligible_fixture","fixture","watch")
        self.assertEqual(result["status"],"rejected")
        self.assertEqual(self.store.load()["revision"],0)
        r=game.record_fact(ref,"Authorized fact","gm","fixture")
        self.assertEqual(r["status"],"verified")
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT principal FROM tycoon.operation_principal").fetchone()[0],"gm")
            c.execute("UPDATE tycoon.gm_grant SET enabled=false")
        self.assertEqual(game.load()["status"],"unavailable")
        with self.assertRaisesRegex(StateError,"GM access denied"):
            store.record_fact(self.request(revision=1))
        self.assertEqual(self.store.load()["revision"],1)

    def test_authorized_replay_requires_original_principal(self):
        a=self.bind_fixture_gm("alice")
        b=self.bind_fixture_gm("bob")
        req=self.request()
        r=a.record_fact(req)
        self.assertEqual(a.record_fact(req),r)
        with self.assertRaisesRegex(StateError,"another principal"):
            b.record_fact(req)
        with self.assertRaisesRegex(StateError,"another principal"):
            b.verify(req.context.request_id)
        self.assertEqual(self.store.load()["revision"],1)

    def test_runtime_cannot_grant_authority_or_change_audit(self):
        store=self.bind_fixture_gm()
        store.record_fact(self.request())
        for statement in ("UPDATE tycoon.gm_grant SET allowed_kinds=ARRAY['payment']",
                          "DELETE FROM tycoon.operation_principal",
                          "UPDATE tycoon.operation_principal SET principal='other'"):
            with self.assertRaises(psycopg.errors.InsufficientPrivilege):
                with psycopg.connect(self.runtime) as c:
                    c.execute(statement)

    def test_checkpoint_restore_rehearsal_preserves_rng_and_continuation(self):
        from tempfile import TemporaryDirectory
        from tycoon_engine.checkpoint import capture,restore_rehearsal
        from tycoon_engine.authority import bind_gm
        self.seed_character()
        self.seed_time()
        self.bind_fixture_gm("checkpoint-gm",("record_fact",))
        reward=self.effect(0,"fixed_practice")
        self.store.apply_progression(reward)
        advance=self.time_request(1,12)
        first=self.store.advance_time(advance)
        self.assertEqual(first["receipt"]["tick"],5)
        target="tycoon_restore_"+uuid4().hex
        with psycopg.connect(ADMIN,autocommit=True) as c:
            c.execute(sql.SQL("CREATE DATABASE {}").format(sql.Identifier(target)))
            c.execute(sql.SQL("REVOKE ALL ON DATABASE {} FROM PUBLIC").format(sql.Identifier(target)))
            c.execute(sql.SQL("GRANT CONNECT ON DATABASE {} TO {}").format(sql.Identifier(target),sql.Identifier(self.role)))
        def cleanup():
            with psycopg.connect(ADMIN,autocommit=True) as c:
                c.execute(sql.SQL("DROP DATABASE IF EXISTS {}").format(sql.Identifier(target)))
        self.addCleanup(cleanup)
        restored_owner=make_conninfo(self.owner,dbname=target)
        restored_runtime=make_conninfo(self.runtime,dbname=target)
        commit="a"*40
        with TemporaryDirectory() as tmp:
            path=Path(tmp)/"checkpoint"
            m=capture(self.owner,path,expected_campaign=self.identity,source_commit=commit)
            self.assertEqual(m["binding"]["revision"],2)
            with self.assertRaisesRegex(StateError,"separate disposable"):
                restore_rehearsal(self.owner,path,expected_campaign=self.identity,expected_source_commit=commit)
            r=restore_rehearsal(restored_owner,path,expected_campaign=self.identity,expected_source_commit=commit)
            self.assertEqual(r["status"],"verified_rehearsal")
            with self.assertRaisesRegex(StateError,"not empty"):
                restore_rehearsal(restored_owner,path,expected_campaign=self.identity,expected_source_commit=commit)
        restored=CampaignStore(restored_runtime,self.identity,self.package)
        self.assertEqual(restored.advance_time(advance),first)
        resume=ResumeTime(Context(self.identity,1,2,uuid4()),first["receipt"]["pending"]["id"],"start","fixture")
        self.assertEqual(restored.advance_time(resume),self.store.advance_time(resume))
        second=self.effect(3,"fixed_practice")
        self.assertEqual(restored.apply_progression(second),self.store.apply_progression(second))
        with psycopg.connect(self.owner) as a,psycopg.connect(restored_owner) as b:
            query="SELECT stream,counter,selected FROM tycoon.rng_draw ORDER BY stream,counter"
            self.assertEqual(a.execute(query).fetchall(),b.execute(query).fetchall())
        gm=bind_gm(restored_runtime,self.identity,self.package,verified_principal="checkpoint-gm")
        self.assertEqual(gm.load()["revision"],4)
        with self.assertRaises(psycopg.errors.InsufficientPrivilege):
            with psycopg.connect(restored_runtime) as c:
                c.execute("UPDATE tycoon.gm_grant SET enabled=false")

    def test_checkpoint_refuses_unverified_and_tampered_archive(self):
        from tempfile import TemporaryDirectory
        from tycoon_engine.checkpoint import capture,restore_rehearsal
        req=self.request()
        self.store._commit_fact(req)
        with TemporaryDirectory() as tmp:
            path=Path(tmp)/"checkpoint"
            with self.assertRaisesRegex(StateError,"requires verified"):
                capture(self.owner,path,expected_campaign=self.identity,source_commit="a"*40)
            self.assertFalse(path.exists())
            self.store.verify(req.context.request_id)
            capture(self.owner,path,expected_campaign=self.identity,source_commit="a"*40)
            with (path/"campaign.dump").open("ab") as f:
                f.write(b"tampered")
            with self.assertRaisesRegex(StateError,"archive mismatch"):
                restore_rehearsal(self.owner,path,expected_campaign=self.identity,expected_source_commit="a"*40)

    def test_schema_v1_upgrade_preserves_existing_state(self):
        from tempfile import TemporaryDirectory
        from tycoon_engine.checkpoint import capture
        from tycoon_engine.migration import migrate_v1_rehearsal
        self.seed_economy()
        self.seed_character()
        # A representative old-format verified fact and receipt.
        from tycoon_engine.persistence import canonical,digest
        from psycopg.types.json import Jsonb
        req=self.request()
        payload=req.payload()
        receipt=self.store._receipt(self.identity,1,1,0,req.context.request_id,req.fact,req.visibility)
        with psycopg.connect(self.owner) as c:
            c.execute("""INSERT INTO tycoon.operation
                (request_id,generation,base_revision,result_revision,payload,payload_hash,receipt,verified)
                VALUES (%s,1,0,1,%s,%s,%s,true)""",
                (req.context.request_id,payload,digest(payload),Jsonb(receipt)))
            c.execute("INSERT INTO tycoon.narrative_fact VALUES (%s,0,%s,%s)",
                      (req.context.request_id,req.fact,req.visibility))
            c.execute("UPDATE tycoon.campaign SET revision=1")
        with self.assertRaisesRegex(StateError,"binding mismatch"):
            self.store.load()
        with TemporaryDirectory() as tmp:
            m=capture(self.owner,Path(tmp)/"old",expected_campaign=self.identity,source_commit="a"*40)
            result=migrate_v1_rehearsal(self.owner,checkpoint_manifest=m)
            self.assertEqual(result["binding"]["schema_version"],2)
            with self.assertRaisesRegex(StateError,"binding mismatch"):
                migrate_v1_rehearsal(self.owner,checkpoint_manifest=m)
        self.assertEqual(self.store.load()["facts"][0]["fact"],req.fact)
        self.assertEqual(self.store.holdings("hero")["cash_minor"],{"CR":"10000"})
        self.assertEqual(self.store.record_fact(req)["status"],"verified")
        self.assertEqual(self.store.record_fact(self.request(revision=1))["status"],"verified")

    def test_generation_rehearsal_invalidates_old_references_and_keeps_opening_time(self):
        from tempfile import TemporaryDirectory
        from tycoon_engine.checkpoint import capture
        from tycoon_engine.migration import invalidate_generation_rehearsal
        from tycoon_engine.gameplay import Gameplay
        self.seed_economy()
        game=Gameplay(self.store)
        old=game.advance(game.load()["next_context"],3,"fixture")
        self.assertEqual(old["status"],"verified")
        stale=old["next_context"]
        with TemporaryDirectory() as tmp:
            m=capture(self.owner,Path(tmp)/"checkpoint",expected_campaign=self.identity,source_commit="a"*40)
            r=invalidate_generation_rehearsal(self.owner,checkpoint_manifest=m,reason="Synthetic restore cutover",
                                             minimum_generation=5)
            self.assertEqual(r["binding"]["generation"],6)
            self.assertEqual(r["binding"]["revision"],1)
            self.assertEqual(r["binding"]["tick"],3)
        self.assertEqual(game.record_fact(stale,"Old context","player","fixture")["status"],"rejected")
        self.assertEqual(game.status(old["request_id"])["status"],"previous_generation")
        result=game.purchase_and_advance(game.load()["next_context"],"player","seller","CR","20.00",
                                          "eligible_fixture",8,"fixture","watch")
        self.assertEqual(result["status"],"verified")
        self.assertEqual(result["outcome"]["opening_tick"],3)
        self.assertEqual(result["outcome"]["ending_tick"],8)
        self.assertEqual(result["outcome"]["benefit_delta_minor"],"666")
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT generation,previous_generation,tick FROM tycoon.generation_transition").fetchone(),(6,1,3))

    def test_authorized_mcp_cross_domain_objective_and_replay(self):
        import asyncio
        from uuid import UUID
        from mcp.client import Client
        from tycoon_engine.gameplay import Gameplay
        from tycoon_engine.mcp_adapter import build_test_server
        self.seed_enterprise()
        self.seed_character()
        self.seed_world()
        gm=self.bind_fixture_gm("owner-gm",("schedule_activity","purchase_and_advance","progression_effect","activate_reward"))
        other=self.bind_fixture_gm("other-gm",("purchase_and_advance",))
        async def run():
            async with Client(build_test_server(Gameplay(gm)),mode="legacy") as client:
                scene=await self.mcp_result(client,"load",{})
                scheduled=await self.mcp_result(client,"time",{"ref":scene["next_context"],"action":{
                    "kind":"schedule_activity","template_id":"negotiation_practice","actor_id":"hero",
                    "start":0,"duration":4,"authority_ref":"fixture"}})
                self.assertEqual(scheduled["status"],"verified")
                ref=scheduled["next_context"]
                action={"kind":"purchase_and_advance","payer":"player","recipient":"seller",
                        "currency":"CR","amount":"20.00","purpose":"eligible_fixture","target":8,
                        "authority_ref":"fixture","asset_id":"watch"}
                result=await self.mcp_result(client,"commerce",{"ref":ref,"action":action})
                self.assertEqual(result["status"],"verified")
                self.assertEqual(result["outcome"]["ending_tick"],8)
                self.assertEqual(result["outcome"]["benefit_delta_minor"],"666")
                self.assertEqual(result["outcome"]["enterprise"]["count"],2)
                self.assertEqual(result["outcome"]["world_check_count"],4)
                self.assertEqual(result["outcome"]["applied_effects"],[{"actor_id":"hero","effect_id":"practice","count":1}])
                self.assertEqual(result["scene"]["revision"],2)
                self.assertLess(len(json.dumps(result)),15000)
                # Lost response: same exact request, fresh client/service.
                async with Client(build_test_server(Gameplay(other)),mode="legacy") as unauthorized:
                    denied=await self.mcp_result(unauthorized,"commerce",{"ref":ref,"action":action})
                    self.assertEqual(denied["status"],"denied")
                    self.assertNotIn("outcome",denied)
                    status=await self.mcp_result(unauthorized,"operation_status",{"request_id":ref["request_id"]})
                    self.assertEqual(status["status"],"denied")
                with self.assertRaisesRegex(StateError,"another principal"):
                    other.operation_context(UUID(ref["request_id"]))
            async with Client(build_test_server(Gameplay(gm)),mode="legacy") as restarted:
                replay=await self.mcp_result(restarted,"commerce",{"ref":ref,"action":action})
                self.assertEqual(replay["outcome"],result["outcome"])
                self.assertEqual(replay["scene"]["revision"],2)
                read=await self.mcp_result(restarted,"inspect",{"topic":"character","subject":"hero"})
                self.assertEqual(read["detail"]["base"],{"negotiation":"3","stamina":"3"})
                balance=await self.mcp_result(restarted,"inspect",{"topic":"holdings","subject":"hero"})
                self.assertEqual(balance["detail"]["cash_minor"],{"CR":"8674"})
        asyncio.run(run())
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT principal,count(*) FROM tycoon.operation_principal GROUP BY principal").fetchall(),[("owner-gm",2)])
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.settlement WHERE kind='purchase'").fetchone()[0],1)

    def initialized_module(self, *, invalid=False, unknown_period=False):
        import shutil
        from tempfile import TemporaryDirectory
        tmp=TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root=Path(tmp.name)/"module"
        shutil.copytree(ROOT/"tests/fixtures/trade",root)
        cfg=json.loads((root/"time.json").read_text())
        cfg.pop("period_mode",None)
        cfg["period_handlers"]={"enterprise_close":"enterprise","world_check":"world"}
        if invalid:
            cfg["activity_templates"]["negotiation_practice"]["completion_effect"]="missing"
        (root/"time.json").write_text(json.dumps(cfg))
        initial={
            "characters":[{"id":"hero","name":"Hero"}],
            "accounts":[{"id":i,"owner_id":o,"control_id":o,"currency":"CR","kind":k}
                for i,o,k in [("issue","world","issuance"),("player","hero","ordinary"),
                              ("seller","merchant","ordinary"),("market","market","ordinary")]],
            "openings":[{"payer":"issue","recipient":i,"currency":"CR","amount_minor":a}
                for i,a in [("player",10000),("seller",1000),("market",10000)]],
            "assets":[{"id":"watch","owner_id":"merchant","name":"Watch","category":"personal"}],
            "periods":[{"id":"world_check","next_tick":2,"cadence":"fixed","interval_ticks":2}],
            "agendas":[{"id":"search","actor_id":"broker","profile":"broker_search"}],
            "tensions":[{"id":"rival_contract","actor_id":"rival","target_id":"hero",
                         "profile":"competition","grievance":5,"stage":0}]}
        if unknown_period:
            initial["periods"].append({"id":"unknown","next_tick":1,"cadence":"fixed","interval_ticks":1})
        (root/"initial.json").write_text(json.dumps(initial))
        return load_package(root)

    def test_module_initialization_and_real_handlers(self):
        from tycoon_engine.persistence import initialize_campaign
        from tycoon_engine.formation import FormEnterprise
        package=self.initialized_module()
        initialize_campaign(self.owner,self.identity,package)
        store=CampaignStore(self.runtime,self.identity,package)
        self.assertEqual(store.holdings("hero")["cash_minor"],{"CR":"10000"})
        self.assertEqual(store.character_view("hero")["base"],{"negotiation":"1","stamina":"4"})
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT sum(balance) FROM tycoon.account").fetchone()[0],0)
        result=store.form_enterprise(FormEnterprise(Context(self.identity,1,0,uuid4()),
            "firm","player","market","hero",100,"10/3","1/2","1/2","fixture"))
        self.assertEqual(result["status"],"verified")
        request=self.time_request(1,8)
        result=store.advance_time(request)
        self.assertEqual(result["receipt"]["enterprise"]["count"],2)
        self.assertEqual(len(result["receipt"]["world"]["checks"]),4)
        self.assertEqual(result["receipt"]["world"]["agendas"][0]["completed_tick"],6)
        self.assertEqual(store.advance_time(request),result)

    def test_module_initialization_rejects_bad_reference(self):
        from tycoon_engine.persistence import initialize_campaign
        with self.assertRaisesRegex(StateError,"invalid pinned activity reference"):
            initialize_campaign(self.owner,self.identity,self.initialized_module(invalid=True))
        with psycopg.connect(self.owner) as c:
            self.assertEqual(c.execute("SELECT count(*) FROM tycoon.campaign").fetchone()[0],0)

    def test_module_initialization_rejects_unknown_period_atomically(self):
        from tycoon_engine.persistence import initialize_campaign
        with self.assertRaisesRegex(StateError,"unconfigured period handler"):
            initialize_campaign(self.owner,self.identity,self.initialized_module(unknown_period=True))
        with psycopg.connect(self.owner) as c:
            for table in ("campaign","account","posting","character","period"):
                self.assertEqual(c.execute("SELECT count(*) FROM tycoon."+table).fetchone()[0],0)
