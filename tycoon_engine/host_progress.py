"""Exact cumulative XP and irreversible earned level/evolution thresholds."""
from fractions import Fraction
from math import isqrt
from .persistence import StateError


def level_for(xp):
    xp=Fraction(xp)
    if xp<0:
        raise StateError("negative net host XP")
    n=(xp//5)
    return (1+isqrt(1+4*n))//2


def thresholds(level):
    result=[n for n in (10,25,50,100) if n<=level]
    n=200
    while n<=level:
        result.append(n)
        n*=2
    return result


def state(h):
    return dict(xp=str(Fraction(int(h["xp_n"]),int(h["xp_d"]))),
                highwater=str(int(h["xp_highwater"])),level=str(int(h["level"])),
                evolution=str(int(h["evolution"])),sp=str(int(h["sp"])))


def advance(before,delta):
    xp=Fraction(before["xp"])+Fraction(delta)
    level=max(int(before["level"]),level_for(xp))
    stage=thresholds(level)
    old_stage=int(before["evolution"])
    if old_stage!=len(thresholds(int(before["level"]))):
        raise StateError("host evolution state does not reconcile")
    high=max(int(before["highwater"]),xp//1)
    minted=high-int(before["highwater"])
    return dict(xp=str(xp),highwater=str(high),level=str(level),
                evolution=str(len(stage)),sp=str(int(before["sp"])+minted)),minted,stage[old_stage:]
