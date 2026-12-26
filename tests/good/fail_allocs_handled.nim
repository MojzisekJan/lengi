# lengi: --fail-allocs --leaks
# Every allocation fails once. The list frees what it has, a seq and a string stay usable.
import std / syncio

type
  Cell = object
    next: nil ptr Cell
    value: int

proc free(head: nil ptr Cell) =
  var it = head
  while it != nil:
    let next = it.next
    dealloc it
    it = next

proc build(n: int): nil ptr Cell =
  result = nil
  for i in 0 ..< n:
    let c = cast[nil ptr Cell](alloc(sizeof(Cell)))
    if c == nil:
      free result
      return nil
    c.next = result
    c.value = i
    result = c

proc names(n: int): seq[string] =
  result = @[]
  for i in 0 ..< n: result.add "item number " & $i

proc main() =
  let list = build(6)
  if list == nil: echo "no memory"
  else:
    echo list.value
    free list
  var total = 0
  for name in names(40):
    if not isOom(name): total += name.len
  echo total

main()
