# expect: bad-call 6
import std/syncio
func clz(x: uint32): cint {.importc: "__builtin_clz", nodecl.}

proc bitLength(x: uint32): int {.noinline.} =
  result = 32 - int(clz(x))

proc main =
  echo bitLength(9'u32)
  echo bitLength(0'u32)

main()
