# moveMem with regions that overlap in both directions.
import std/syncio

proc main =
  let p = cast[ptr UncheckedArray[int32]](alloc(700 * sizeof(int32)))
  for i in 0..699:
    p[i] = int32(i)
  moveMem(addr p[1], p, 600 * sizeof(int32))
  echo p[0], " ", p[1], " ", p[600], " ", p[601]
  moveMem(p, addr p[100], 600 * sizeof(int32))
  echo p[0], " ", p[500], " ", p[501], " ", p[599]
  dealloc(p)

main()
