import std/syncio
type Item = object
  name: string
  data: seq[int]
proc total(s: seq[int]): int =
  result = 0
  for x in s: result += x
proc borrowed(s: seq[int]): int =
  let t = s             # needless
  result = total(t)
proc snapshot(s: var seq[int]): int =
  let t = s             # needed, the original changes
  s[0] = 9
  result = total(t)
proc own(s: seq[int]): int =
  var t = s             # needed, the copy changes
  t[0] = 7
  result = total(t)
proc grows(s: seq[int]): int =
  var t = s             # needed, the copy grows
  t.add 1
  result = total(t)
proc names(s: seq[string]): int =
  let t = s             # needless
  result = t.len + t[0].len
proc items2(s: seq[Item]): int =
  let t = s             # needless, with the block of the item
  result = t[0].data.len
proc lists(s: seq[seq[int]]): int =
  let t = s             # needless, with the blocks of both items
  result = t[1][0]
proc main =
  var a = @[1, 2, 3]
  echo borrowed(a), " ", snapshot(a), " ", own(a), " ", grows(a)
  echo names(@["a", "b"]), " ", items2(@[Item(name: "x", data: @[1])]), " ", lists(@[@[1], @[2]])
main()
