# expect: leak 4
import std/syncio
proc work() =
  let p = cast[ptr int](alloc0(sizeof(int)))
  echo p[]
work()
