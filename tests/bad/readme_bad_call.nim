# expect: bad-call 5
import std/syncio
proc half(x: float): float = x / 2.0
let f = cast[proc (x: int): int {.nimcall.}](half)
echo f(8)
