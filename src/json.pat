"""patedit.json: the state file's JSON, over std.json.

`parse` and `dump` read and write the text (two spaces a level, the
characters beyond ASCII as they are); the `j*_or` readers take a value
of the wrong kind, or an absent member, as their default, so a state
file from another version reads without errors.
"""

from std.json import Json, json_loads, json_dumps

def parse(s: str) -> Json throws ValueError:
    """A JSON text's value.

    s: the text.
    returns: the value.
    throws ValueError: the text is not JSON.
    """
    return json_loads(s)

def dump(v: Json) -> str:
    """A value as JSON text, indented two spaces a level.

    v: the value.
    returns: the text.
    """
    return json_dumps(v, indent = 2, ensure_ascii = false)

def jfield(v: Json, key: str) -> Json:
    """An object's member.

    v: the object.
    key: the member's name.
    returns: its value, null when absent or v is not an object.
    """
    return v.get(key).unwrap_or(JsonNull)

def jitems(v: Json) -> list[Json]:
    """An array's elements.

    v: the array.
    returns: them ([] when v is not an array).
    """
    return v.as_list().unwrap_or([])

def jkeys(v: Json) -> list[str]:
    """An object's member names, in order.

    v: the object.
    returns: them ([] when v is not an object).
    """
    match v.as_dict():
        case Some(d):
            return d.keys()
        case None:
            return []

def jstr_or(v: Json, default: str) -> str:
    """A string's text.

    v: the value.
    default: the text when v is not a string.
    returns: the text.
    """
    return v.as_str().unwrap_or(default)

def jint_or(v: Json, default: int) -> int:
    """A number as an int (a float truncated: state files written as
    floats read too).

    v: the value.
    default: the int when v is not a number.
    returns: the int.
    """
    match v:
        case JsonInt(n):
            return n
        case JsonFloat(f):
            return int(f)
        case _:
            return default

def jfloat_or(v: Json, default: float) -> float:
    """A number as a float (an int converted).

    v: the value.
    default: the float when v is not a number.
    returns: the float.
    """
    return v.as_float().unwrap_or(default)

def jbool_or(v: Json, default: bool) -> bool:
    """A boolean.

    v: the value.
    default: the value when v is not a boolean.
    returns: the value.
    """
    return v.as_bool().unwrap_or(default)

def obj(pairs: own list[(str, Json)]) -> Json:
    """An object of its members in order.

    pairs: the members.
    returns: the value.
    """
    var d: dict[str, Json] = {}
    for p in pairs:
        d[p[0]] = p[1].clone()
    return JsonObject(d)

def jstr(s: str) -> Json:
    """A string.

    s: the text.
    returns: the value.
    """
    return JsonStr(s)

def jint(n: int) -> Json:
    """An int.

    n: the int.
    returns: the value.
    """
    return JsonInt(n)

def jfloat(f: float) -> Json:
    """A float.

    f: the float.
    returns: the value.
    """
    return JsonFloat(f)

def jbool(b: bool) -> Json:
    """A boolean.

    b: the value.
    returns: the value.
    """
    return JsonBool(b)

def jarr(xs: own list[Json]) -> Json:
    """An array.

    xs: its elements.
    returns: the value.
    """
    return JsonArray(xs)

def jnull() -> Json:
    """Null.

    returns: the value.
    """
    return JsonNull
