# expect: leak 7
# lengi: --fail-allocs
# The way out for the second allocation forgets the first block.
import std / syncio

proc sum(n: int): int =
  let a = cast[ptr UncheckedArray[int]](alloc(n * sizeof(int)))
  if a == nil: return -1
  let b = cast[ptr UncheckedArray[int]](alloc(n * sizeof(int)))
  if b == nil: return -1
  result = 0
  for i in 0 ..< n:
    a[i] = i
    b[i] = i
    result += a[i] + b[i]
  dealloc b
  dealloc a

echo sum(10)
