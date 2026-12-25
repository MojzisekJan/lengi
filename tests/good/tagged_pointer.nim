# The low bits of an aligned pointer hold a tag.
import std/syncio

type
  Leaf = object
    value: int
  Branch = object
    left, right: uint

proc leaf(value: int): uint =
  let p = cast[ptr Leaf](alloc(sizeof(Leaf)))
  p.value = value
  result = cast[uint](p) or 1'u

proc branch(left, right: uint): uint =
  let p = cast[ptr Branch](alloc(sizeof(Branch)))
  p.left = left
  p.right = right
  result = cast[uint](p) or 2'u

proc sum(t: uint): int =
  if (t and 3'u) == 1'u:
    result = cast[ptr Leaf](t and not 3'u).value
  else:
    let b = cast[ptr Branch](t xor 2'u)
    result = sum(b.left) + sum(b.right)

proc free(t: uint) =
  if (t and 3'u) == 2'u:
    let b = cast[ptr Branch](t - 2'u)
    free(b.left)
    free(b.right)
  dealloc(cast[pointer](t and not 3'u))

proc main =
  let t = branch(branch(leaf(1), leaf(2)), leaf(39))
  echo sum(t), " ", t and 3'u
  free(t)

main()
