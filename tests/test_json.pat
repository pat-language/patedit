"""The state file's JSON."""

from std.json import Json
from patedit.json import parse, dump, obj, jstr, jint, jfloat, jbool, jarr, jnull, jfield, jitems, jstr_or, jint_or, jfloat_or, jbool_or

def test_round_trip() throws ValueError:
    """A value written and read back is the same.

    throws ValueError: TODO
    """
    var v = obj(
        [("a", jint(3)), ("s", jstr("x \"q\"\n日本")), ("l", jarr([jbool(true), jnull()])), ("e", obj([]))],
    )
    var t = dump(v)
    var w = parse(t)
    assert jint_or(jfield(w, "a"), 0) == 3
    assert jstr_or(jfield(w, "s"), "") == "x \"q\"\n日本"
    assert len(jitems(jfield(w, "l"))) == 2
    assert jbool_or(jitems(jfield(w, "l"))[0], false)
    assert jint_or(jfield(w, "missing"), 7) == 7
    assert dump(w) == t
    assert jint_or(jitems(jfield(parse("{\"k\": [1, 2.5, -3e2]}"), "k"))[2], 0) == -300

def test_floats() throws ValueError:
    """A float written and read back is the same; an int reads as a
    float; anything else gives the default.

    throws ValueError: the text is not JSON.
    """
    var w = parse(dump(obj([("f", jfloat(0.3)), ("i", jint(2)), ("s", jstr("x"))])))
    assert jfloat_or(jfield(w, "f"), 0.0) == 0.3
    assert jfloat_or(jfield(w, "i"), 0.0) == 2.0
    assert jfloat_or(jfield(w, "s"), 0.5) == 0.5
    assert jfloat_or(jfield(w, "missing"), 0.5) == 0.5
