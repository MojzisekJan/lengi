# expect: double-free 11
import std/syncio

proc main =
  var a = @[1, 2, 3]
  block:
    var b: seq[int] = @[]
    copyMem(addr b, addr a, sizeof(seq[int]))
    echo b.len
  echo "destroying the second"
  a = @[]
  echo a.len

main()
