import unittest
from tycoon_engine.rng import select
from tycoon_engine.persistence import StateError


class RandomTest(unittest.TestCase):
    def test_deterministic_and_domain_separated(self):
        seed=bytes(range(32))
        choices=[("a",1),("b",2),("c",3)]
        a=[select(seed,"system.rewards",i,"fixture",choices) for i in range(32)]
        self.assertEqual(a,[select(seed,"system.rewards",i,"fixture",choices) for i in range(32)])
        self.assertNotEqual(a,[select(seed,"world.conflict",i,"fixture",choices) for i in range(32)])
        self.assertEqual(set(a),{"a","b","c"})

    def test_invalid_weights_and_fixed_choice(self):
        seed=bytes(32)
        self.assertEqual(select(seed,"s",0,"p",[("one",1)]),"one")
        for choices in ([],[("a",0)],[("a",True)],[("a",1),("a",2)],[("a",1<<257)]):
            with self.assertRaises(StateError):
                select(seed,"s",0,"p",choices)
