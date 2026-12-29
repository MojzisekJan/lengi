## Results of other types, and clauses with numbers, texts and calls.
import std / [syncio, cmdline, strutils]
{.feature: "externalProofs".}
{.feature: "assumeSync".}

proc count(x: int): uint {.ensures: result < 100'u.} = uint(x) + 3'u

proc share(x: int): float {.ensures: result < 100.0.} = float(x) / 4.0

proc letter(x: int): char {.ensures: result < 'z'.} = (if x > 1: 'b' else: 'c')

proc thirds(x: int): int {.requires: x div 3 > 1 and x mod 3 == 0.} = x div 3

proc sizeOf2(s: string): int {.requires: s.find('b') >= 0 and s.find("no") < 0.} = s.len

iterator parts(s: sink string; n: int): char {.requires: n > 1 and s.len > 2.} =
  for i in 0 ..< n: yield s[i]

proc text(n: int): string = $n & "00"

proc main() =
  let what = if paramCount() > 0: paramStr(1) else: ""
  echo count(2), " ", share(3), " ", letter(1)
  for c in parts(text(4), 2): echo c
  if what == "thirds": echo thirds(paramCount() + 6)
  if what == "text": echo sizeOf2(what[0 .. 1] & "nob")
  if what == "parts":
    for c in parts(text(4), letter(what.len).ord - ord('a')): echo c
main()
