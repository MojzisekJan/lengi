# Results of all atomic operations, in several sizes.
import std/[syncio, atomics]

proc all[T: SomeInteger](start: T) =
  var x = start
  var expected = start
  echo int(atomicFetchAdd(x, T(5))), " ", int(atomicFetchSub(x, T(2))), " ", int(atomicFetchAnd(x, T(0x6f))), " ",
    int(atomicFetchOr(x, T(0x11))), " ", int(atomicFetchXor(x, T(0x7f))), " ", int(atomicLoad(x))
  echo atomicCompareExchange(x, expected, T(9)), " ", int(expected) == int(x), " ", atomicCompareExchange(x, expected, T(9)), " ", int(x)
  echo int(atomicExchange(x, T(33))), " ", int(x)
  atomicStore(x, T(44))
  echo int(atomicLoad(x))

proc main =
  # the neighbours must stay as they are
  all 100'u8
  all 300'u16
  all 70000'i32
  all 1 shl 40
  var row = [1'u8, 255'u8, 3'u8]
  discard atomicFetchAdd(row[1], 1'u8)
  echo row[0], " ", row[1], " ", row[2]

main()
