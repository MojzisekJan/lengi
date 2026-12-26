# lengi: --exclusive
import std / [syncio, rawthreads, locks]

# Uses of `var` parameters whose location is also reached in another way, without a wrong result.

{.feature: "assumeSync".}

type
  Item = object
    n, seen: int
  Box = ref object
    items: seq[Item]

proc passOn(item: var Item; depth: int) {.noinline.} =
  item.n = item.n + 1
  if depth > 0: passOn item, depth - 1
  item.seen = item.n

proc otherField(n: var int; box: Box) {.noinline.} =
  n = n + 1
  box.items[0].seen = 9
  n = n + 1

proc otherItem(item: var Item; box: Box) {.noinline.} =
  item.n = item.n + 1
  box.items[1] = Item(n: 100, seen: 0)
  item.n = item.n + box.items[1].n

proc sameValue(item: var Item; box: Box) {.noinline.} =
  let n = item.n
  box.items[0].n = n
  item.n = item.n + 1

proc lastUse(item: var Item; box: Box) {.noinline.} =
  item.n = item.n + 1
  box.items[0].n = 40

proc overwrite(item: var Item; box: Box) {.noinline.} =
  box.items[0].n = 50
  item.n = 60

proc nth(box: var Box; i: int): var Item {.noinline.} = box.items[i]

proc sum(items: seq[Item]; n: var int) {.noinline.} =
  for item in items: n = n + item.n

var
  lock: Lock
  shared = 0

proc work(n: var int) {.noinline.} =
  for _ in 1 .. 20:
    acquire lock
    n = n + 1
    release lock

proc thread(arg: pointer) {.nimcall.} = work shared

proc main() =
  var box = Box(items: @[Item(n: 1, seen: 0), Item(n: 2, seen: 0)])
  passOn box.items[0], 3
  let same = box
  otherField box.items[0].n, same
  otherItem box.items[0], box
  sameValue box.items[0], box
  echo box.items[0].n, " ", box.items[0].seen
  lastUse box.items[0], box
  echo box.items[0].n
  overwrite box.items[0], box
  nth(box, 1).n = 5
  sum box.items, nth(box, 0).n
  echo box.items[0].n, " ", box.items[1].n

  initLock lock
  var threads = default(array[2, RawThread])
  for t in mitems(threads):
    try: create t, thread, nil
    except: quit 1
  for t in mitems(threads): join t
  echo shared

main()
