# Procs in Nim 2 for --growth, see tgrowth.nim.
import std/algorithm

type Item = object
  name: string
  size: int

proc hasTwice(s: seq[int]): bool =
  for i in 0 ..< s.len:
    for j in i + 1 ..< s.len:
      if s[i] == s[j]: return true

proc pairsOf[T](s: seq[T]): int =
  ## An instance has the place of the generic proc.
  for x in s:
    for y in s:
      if x.name.len == y.name.len: inc result

proc total(items: seq[Item]): int =
  for x in items: result += x.size

proc sorted(s: seq[int]): seq[int] =
  result = s
  result.sort()

for n in [10, 20, 40, 80, 160, 320, 400]:
  var numbers: seq[int]
  var items: seq[Item]
  for i in 0 ..< n:
    numbers.add n - i
    items.add Item(name: "a" & $i, size: i)
  echo hasTwice(numbers), " ", pairsOf(items), " ", total(items), " ", sorted(numbers)[0]
