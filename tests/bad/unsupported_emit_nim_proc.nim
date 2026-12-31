# expect: unsupported 7
import std/syncio

proc twice(x: int): int {.noinline.} = x * 2
proc callTwice(): int {.importc: "call_twice", nodecl.}

{.emit: ["long long call_twice(void) { return ", twice, "(4); }"].}
echo callTwice()
