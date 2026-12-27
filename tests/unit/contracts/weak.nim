## Procs with an `ensures` that says less than the proc does.
import std / [syncio, assertions, cmdline]
{.feature: "externalProofs".}

type Tone = enum dull, mid, bright

proc largest(s: seq[int]): int {.requires: s.len > 0, ensures: result >= s[0].} =
  result = s[0]
  for x in items(s):
    if x > result: result = x

proc sortPair(s: var seq[int]) {.ensures: s.len == old(s.len).} =
  if s.len == 2 and s[0] > s[1]:
    let first = s[0]
    s[0] = s[1]
    s[1] = first

proc exact(x: int): int {.ensures: result == 2 * x.} = 2 * x

proc later(x: int): int {.ensures: result != 1.} = x + 3

proc tone(on: bool): Tone {.ensures: result != dull.} = (if on: bright else: mid)

proc name[T](list: seq[T]; text: string): string {.ensures: result.len < 9.} = text & "s"

proc isSmall(x: int): bool {.ensures: result or x > 2.} = x < 5

proc notCalled(x: int): int {.ensures: result >= 0.} = 0

proc main() =
  echo largest(@[3, 9, 4])
  var s = @[2, 1]
  sortPair s
  echo s[0]
  echo exact(4)
  assert later(4) == 7
  echo ord(tone(true)), ord(tone(false))
  echo name(@[5], "int"), name(@[true], "bool")
  echo isSmall(2), isSmall(9)
  if paramCount() > 0:
    echo exact(-largest(@[1]))
    quit 4
main()
