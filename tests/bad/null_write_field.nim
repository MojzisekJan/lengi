# expect: null-access 15
import std/syncio

type Node = object
  id: int
  weight: int

proc lookup(n: int): unchecked ptr Node =
  
  result = nil
  if n >= 0: result = cast[ptr Node](alloc(sizeof(Node)))

proc main =
  let p = lookup(-1)
  p.weight = 5
  echo "written"

main()
