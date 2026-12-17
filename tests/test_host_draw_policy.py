from fractions import Fraction
from pathlib import Path
from unittest import TestCase
from tycoon_engine.modules import load_package
from tycoon_engine.host_draw import config,rarity_choices

class HostDrawPolicyTest(TestCase):
    def test_neutral_and_positive_tilt(self):
        g=config(load_package(Path(__file__).resolve().parents[1]/"campaign/package"))
        for kind,weights in g["rarity_weights"].items():
            neutral=rarity_choices(g,kind,Fraction(100))
            self.assertEqual([w for _,w in neutral],[w*100000 for w in weights])
            high=rarity_choices(g,kind,Fraction(200))
            self.assertEqual(sum(w for _,w in high),1000000000)
            self.assertTrue(all(w>0 for _,w in high))
            self.assertGreater(high[-1][1],neutral[-1][1])
            extreme=rarity_choices(g,kind,Fraction(10**30))
            self.assertTrue(all(w>0 for _,w in extreme))
            self.assertEqual(sum(w for _,w in extreme),1000000000)
