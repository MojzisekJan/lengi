import std/syncio

type Item = object
  id: int
  values: seq[int]

proc total(items: seq[Item]): int {.noinline.} =
  result = 0
  for i in 0 ..< items.len:
    when defined(copies):
      let it = items[i]
      for v in it.values: result += v
    else:
      for v in items[i].values: result += v

proc main() =
  var items: seq[Item] = @[]
  for i in 1 .. 20: items.add Item(id: i, values: @[i, i + 1])
  var sum = 0
  for round in 1 .. (when defined(rounds): 9 elif defined(fewer): 1 else: 3): sum += total(items)
  echo sum

main()
