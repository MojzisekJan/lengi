import std / syncio

proc bits(x: float): uint64 = cast[uint64](x)

proc raise2(x: var int) =
  let p = addr x
  p[] = p[] * 2

proc small(n: int): int =
  {.assume: n < 10.}
  result = n + 1

proc unused(c: ptr UncheckedArray[int]): int =
  # Not called.
  result = c[1]

proc main(n: int) =
  var k = n
  if n > 5:
    let q = addr k
    echo q[]
  elif n > 3:
    echo bits(1.5)
  raise2 k
  echo small(k)

main 1
