# expect: null-access 11
# lengi: --max-heap:1
# A program that does not look at the result of realloc.
type Bytes = ptr UncheckedArray[int]

var p = cast[Bytes](alloc(8))
var size = 1
while size < 1_000_000:
  size *= 2
  p = cast[Bytes](realloc(p, size * 8))
  p[0] = size
dealloc p
