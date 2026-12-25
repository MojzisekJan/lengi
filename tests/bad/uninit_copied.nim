# expect: uninit-use 15
import std/syncio

type Item = object
  id: int32
  price: int32

proc main =
  let a = cast[ptr Item](alloc(sizeof(Item)))
  a.id = 7
  # copying the unset field is fine, using the copy is not
  var b = a[]
  let c = b
  echo c.id
  if c.price > 10:
    echo "expensive"
  dealloc(a)

main()
