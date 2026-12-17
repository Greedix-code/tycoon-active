from datetime import datetime
from fractions import Fraction
import unittest

from tycoon_engine.time_activity import (Activity, Appointment, Calendar, Period,
    TimeError, TimeState, advance, next_appointment, resume)


class TimeTest(unittest.TestCase):
    def test_zero_time(self):
        state = TimeState()
        self.assertEqual(advance(state, 0).state, state)

    def test_invalid_time(self):
        with self.assertRaises(TimeError):
            advance(TimeState(tick=4), 3)
        with self.assertRaises(TimeError):
            advance(TimeState(), True)

    def test_exact_parallel_accrual(self):
        s = TimeState(activities=(Activity("work", 0, 10, ("actor",), Fraction(1, 3)),
                                  Activity("passive", 2, 8, (), Fraction(1, 7))))
        r = advance(s, 10)
        self.assertEqual({a.id:a.progress for a in r.state.activities},
                         {"work":Fraction(10,3), "passive":Fraction(6,7)})
        self.assertEqual([e.identity for e in r.occurrences],
                         [("activity_completed","passive",8),("activity_completed","work",10)])

    def test_overlap_and_adjacent(self):
        with self.assertRaisesRegex(TimeError, "overlapping"):
            advance(TimeState(activities=(Activity("a",0,5,("actor",)),
                                          Activity("b",4,8,("actor",)))), 8)
        r = advance(TimeState(activities=(Activity("a",0,5,("actor",)),
                                        Activity("b",5,8,("actor",)))),8)
        self.assertEqual(r.state.tick,8)

    def test_segmented_equivalence(self):
        s = TimeState(activities=(Activity("a",0,9,(),Fraction(1,3)),),
                      periods=(Period("pulse",3,"fixed",3),))
        combined = advance(s,12)
        first = advance(s,4)
        second = advance(first.state,12)
        self.assertEqual(combined.state,second.state)
        self.assertEqual(combined.occurrences,first.occurrences+second.occurrences)

    def test_period_at_current_tick(self):
        s = TimeState(periods=(Period("p",0,"fixed",4),))
        r = advance(s,8)
        self.assertEqual([e.tick for e in r.occurrences],[0,4,8])
        self.assertEqual(advance(r.state,8).occurrences,())

    def test_calendar_boundaries_leap_year(self):
        cal = Calendar(datetime(2028,2,28,23,0))
        s = TimeState(periods=(Period("day",cal.next_boundary(0,"daily"),"daily"),
                              Period("month",cal.next_boundary(0,"monthly"),"monthly")))
        r = advance(s,1500,calendar=cal)
        self.assertEqual([(e.source,e.tick) for e in r.occurrences],
                         [("day",60),("day",1500),("month",1500)])
        self.assertEqual(cal.date_at(1500),datetime(2028,3,1))

    def test_appointment_interrupt_and_resume(self):
        s = TimeState(appointments=(Appointment("meeting",5,8),Appointment("next",10,12)),
                      periods=(Period("close",5,"fixed",5),),
                      activities=(Activity("passive",0,20),))
        r = advance(s,20)
        self.assertEqual((r.state.tick,r.remaining),(5,15))
        self.assertEqual([e.identity for e in r.occurrences],[("period_due","close",5)])
        self.assertEqual(r.state.activities[0].progress,Fraction(5))
        self.assertEqual(next_appointment(r.state).id,"meeting")
        with self.assertRaises(TimeError):
            advance(r.state,20)
        with self.assertRaises(TimeError):
            resume(r.state,r.state.pending.id,"invent")
        r2 = resume(r.state,r.state.pending.id,"start")
        self.assertEqual(r2.state.tick,10)
        self.assertEqual(next_appointment(r2.state).id,"next")
        self.assertEqual(r2.state.pending.target,20)
        self.assertEqual([e.identity for e in r2.occurrences],
                         [("appointment_elapsed","meeting",8),("period_due","close",10)])

    def test_same_tick_required_items(self):
        s = TimeState(appointments=(Appointment("b",5,7),Appointment("a",5,6)))
        r = advance(s,5)
        self.assertEqual(r.state.pending.appointment_id,"a")
        r2 = resume(r.state,r.state.pending.id,"start")
        self.assertEqual(r2.state.pending.appointment_id,"b")
        self.assertEqual(next_appointment(r2.state).id,"b")

    def test_optional_does_not_block(self):
        s = TimeState(appointments=(Appointment("optional",3,5,False),))
        self.assertEqual(advance(s,10).state.tick,10)

    def test_work_limit_durable_plan(self):
        s = TimeState(periods=(Period("p",2,"fixed",2),))
        r = advance(s,8,max_boundaries=2)
        self.assertEqual(r.state.tick,4)
        self.assertEqual(r.state.pending.kind,"work_limit")
        final = resume(r.state,r.state.pending.id,"continue")
        self.assertEqual(final.state,advance(s,8).state)
        self.assertEqual(r.occurrences+final.occurrences,advance(s,8).occurrences)

    def test_reject_skipped_cursor(self):
        with self.assertRaises(TimeError):
            advance(TimeState(tick=5,periods=(Period("p",4,"fixed",2),)),6)
