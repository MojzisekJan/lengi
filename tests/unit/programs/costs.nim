import std/syncio

type Item = object
  name: string
  values: seq[int]

proc total(items: seq[Item]): int =
  result = 0
  for i in 0 ..< items.len:
    let it = items[i]
    for v in it.values: result += v + it.name.len

proc main =
  let items = @[Item(name: "a name that needs a heap block", values: @[1, 2]), Item(name: "short", values: @[3])]
  var unused {.used.} = newSeq[int](100)
  echo total(items)
  var more = items
  more[1].name = "other"
  echo more.len, items.len

main()
