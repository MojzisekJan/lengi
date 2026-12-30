# The way out for the second allocation forgets the first block. Nothing else allocates here: `echo` would, and how
# often depends on the version of the standard library.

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

var total = 0
for n in 1 .. 5: total += sum(n)
discard total
