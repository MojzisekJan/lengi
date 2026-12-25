# The branches of a variant object share their memory. Changing the kind writes a new object.
import std/syncio

type
  Kind = enum
    Number, Text, List
  Value = object
    id: int32
    case kind: Kind
    of Number:
      num: float
    of Text:
      str: string
    of List:
      items: seq[int]

proc show(v: Value) =
  case v.kind
  of Number: echo v.id, " number ", v.num
  of Text: echo v.id, " text ", v.str
  of List:
    var sum = 0
    for x in v.items: sum = sum + x
    echo v.id, " list ", v.items.len, " ", sum

proc main =
  var v = Value(id: 1'i32, kind: Number, num: 2.5)
  show(v)
  v = Value(id: 2'i32, kind: Text, str: "a text that needs a block of its own")
  show(v)
  let old = v
  v = Value(id: 3'i32, kind: List, items: @[1, 2, 3])
  show(v)
  show(old)
  var all: seq[Value] = @[]
  for i in 0..5:
    if i mod 2 == 0: all.add Value(id: int32(i), kind: Text, str: "entry")
    else: all.add Value(id: int32(i), kind: List, items: @[i, i])
  for x in all: show(x)

main()
