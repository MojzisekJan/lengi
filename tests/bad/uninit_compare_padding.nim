# expect: uninit-use 19
import std/syncio

type Pair = object
  small: int8
  big: int64

proc newPair(small: int8; big: int64): ptr Pair =
  result = cast[ptr Pair](alloc(sizeof(Pair)))
  result.small = small
  result.big = big

proc memcmp(a, b: unchecked pointer; n: csize_t): cint {.importc, header: "<string.h>".}

proc main =
  # the seven bytes between the fields were never written
  let a = newPair(1'i8, 2)
  let b = newPair(1'i8, 2)
  echo memcmp(a, b, csize_t(sizeof(Pair))) == 0
  dealloc(a)
  dealloc(b)

main()
