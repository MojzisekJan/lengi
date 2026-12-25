# expect: unsupported 7
# system: linux
import std/syncio

var limit {.importc: "limit", nodecl.}: cint

{.emit: "_Decimal64 price; int limit = 12;".}
echo limit
