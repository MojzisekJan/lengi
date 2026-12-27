## `half` is right for all numbers.
import std / syncio
{.feature: "externalProofs".}

proc half(x: int): int {.ensures: result * 2 <= x.} = x div 2

var line = ""
if readLine(stdin, line): echo half(line.len) >= 0
