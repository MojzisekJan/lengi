## `half` breaks its contract for a line with an odd length. The output is the same.
import std / syncio
{.feature: "externalProofs".}

proc half(x: int): int {.ensures: result * 2 <= x.} = (x + 1) div 2

var line = ""
if readLine(stdin, line): echo half(line.len) >= 0
