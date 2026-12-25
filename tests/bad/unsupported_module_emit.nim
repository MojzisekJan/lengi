# expect: unsupported 6
import std/syncio

var limit {.importc: "limit", nodecl.}: cint

{.emit: "_Decimal64 price; int limit = 12;".}
echo limit
