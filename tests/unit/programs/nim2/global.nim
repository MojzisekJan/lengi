var plain: array[3, int32]

proc fill(p: ptr UncheckedArray[int32]; n: int) =
  for i in 0 ..< n: p[i] = int32(i)

fill(cast[ptr UncheckedArray[int32]](addr plain), 4)
