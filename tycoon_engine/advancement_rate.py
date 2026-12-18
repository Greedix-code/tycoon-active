"""Exact ordinary advancement rate bands, with no game-design ceiling."""
from fractions import Fraction
from .progression import exact
from .persistence import StateError


def power_band(value):
    ratio=value/200
    if ratio<1:
        raise StateError("invalid high advancement band")
    e=ratio.numerator.bit_length()-ratio.denominator.bit_length()
    if Fraction(2**e)>ratio:
        e-=1
    lower=200*2**e
    return e,Fraction(lower),Fraction(2*lower)


def rate_band(kind,value):
    """Return exact multiplier and adjacent thresholds for chronological splitting."""
    value=exact(value)
    if kind in ("learning","cultivation"):
        if value<200:
            thresholds=(50,90,120,160,200)
            factors=(Fraction(1,2),Fraction(3,4),Fraction(1),Fraction(3,2),Fraction(2))
        else:
            e,low,high=power_band(value)
            return Fraction(2+e),low,high
    elif kind=="conditioning":
        if value<200:
            thresholds=(90,120,160,200)
            factors=(Fraction(2),Fraction(1),Fraction(1,2),Fraction(1,4))
        else:
            e,low,high=power_band(value)
            return Fraction(1,4*2**(1+e)),low,high
    else:
        raise StateError("unknown advancement rate policy")
    lower=None
    for upper,factor in zip(thresholds,factors):
        if value<upper:
            return factor,lower,Fraction(upper)
        lower=Fraction(upper)
    raise StateError("invalid advancement band")


def realm_terms(index):
    """Approved default path, calculated only for a requested realm."""
    if type(index) is not int or index<1:
        raise StateError("positive realm index required")
    threshold=100*10**(index-1)
    return threshold,5*3**(index-1),10*10**(index-1)


def guided_multiplier(kind,level,evolution):
    """Apply only to eligible positive ordinary outputs, not input costs."""
    if type(level) is not int or level<1 or type(evolution) is not int or evolution<0:
        raise StateError("invalid guided advancement state")
    if kind=="learning":
        return 3+Fraction(level-1,5)+2*evolution
    if kind=="cultivation":
        return 2+Fraction(level-1,10)+evolution
    raise StateError("unsupported guided advancement policy")
