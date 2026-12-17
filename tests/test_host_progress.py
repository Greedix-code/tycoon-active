from unittest import TestCase
from tycoon_engine.host_progress import level_for,advance,thresholds

class HostProgressTest(TestCase):
    def test_exact_threshold_and_refund_highwater(self):
        b=dict(xp="0",highwater="0",level="1",evolution="0",sp="100")
        a,m,u=advance(b,"10")
        self.assertEqual((a["level"],m,u),("2",10,[]))
        a,m,u=advance(a,"-5")
        self.assertEqual((a["level"],a["xp"],m),("2","5",0))
        a,m,u=advance(a,"5")
        self.assertEqual((a["sp"],m),("110",0))
        self.assertEqual(level_for("999/100"),1)
    def test_multiple_evolutions(self):
        b=dict(xp="0",highwater="0",level="1",evolution="0",sp="100")
        a,m,u=advance(b,5*400*399)
        self.assertEqual(a["level"],"400")
        self.assertEqual(u,[10,25,50,100,200,400])
        self.assertEqual(a["evolution"],"6")
