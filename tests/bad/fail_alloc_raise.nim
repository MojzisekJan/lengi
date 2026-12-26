# expect: leak 14
# lengi: --fail-allocs
# `make` raises when there is no memory for the object, and the error passes the block of `work`.
import std / syncio

type
  Item = ref object
    id: int

proc make(id: int): Item {.raises.} =
  result = Item(id: id)

proc work(n: int): int {.raises.} =
  let scratch = cast[ptr UncheckedArray[int]](alloc(n * sizeof(int)))
  if scratch == nil: raise OutOfMemError
  result = 0
  for i in 0 ..< n:
    let it = make(i)
    scratch[i] = it.id
    result += scratch[i]
  dealloc scratch

proc main() =
  try: echo work(4)
  except: echo "failed"

main()
