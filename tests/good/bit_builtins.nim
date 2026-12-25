import std/syncio
func popcount(x: uint32): cint {.importc: "__builtin_popcount", nodecl.}
func popcountll(x: uint64): cint {.importc: "__builtin_popcountll", nodecl.}
func clz(x: uint32): cint {.importc: "__builtin_clz", nodecl.}
func clzll(x: uint64): cint {.importc: "__builtin_clzll", nodecl.}
func ctz(x: uint32): cint {.importc: "__builtin_ctz", nodecl.}
func ctzll(x: uint64): cint {.importc: "__builtin_ctzll", nodecl.}
func bswap16(x: uint16): uint16 {.importc: "__builtin_bswap16", nodecl.}
func bswap32(x: uint32): uint32 {.importc: "__builtin_bswap32", nodecl.}
func bswap64(x: uint64): uint64 {.importc: "__builtin_bswap64", nodecl.}
var x = 0x9e3779b97f4a7c15'u64
for i in 0 ..< 70:
  let y = (x shr uint64(i mod 64)) or 0x100000000000'u64
  let z = uint32(y and 0xffffffff'u64) or 0x10000'u32
  echo popcount(z), " ", popcountll(y), " ", clz(z), " ", clzll(y), " ", ctz(z), " ", ctzll(y), " ",
    bswap16(uint16(y and 0xffff'u64)), " ", bswap32(z), " ", bswap64(y)
  x = x * 6364136223846793005'u64 + 1442695040888963407'u64
