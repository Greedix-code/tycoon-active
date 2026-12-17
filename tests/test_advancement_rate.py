from fractions import Fraction
from unittest import TestCase
from tycoon_engine.advancement_rate import rate_band

class AdvancementRateTest(TestCase):
    def test_learning_bands(self):
        for a,b in [(49,"1/2"),(50,"3/4"),(90,"1"),(120,"3/2"),(160,"2"),(200,"2"),(399,"2"),(400,"3"),(800,"4"),(200*2**100,"102")]:
            self.assertEqual(rate_band("learning",a)[0],Fraction(b))
    def test_conditioning_bands(self):
        for a,b in [(89,"2"),(90,"1"),(120,"1/2"),(160,"1/4"),(200,"1/8"),(400,"1/16")]:
            self.assertEqual(rate_band("conditioning",a)[0],Fraction(b))
        self.assertEqual(rate_band("conditioning","359/4"),(Fraction(2),None,Fraction(90)))
