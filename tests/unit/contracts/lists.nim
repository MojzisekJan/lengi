## A module for broken.nim.
{.feature: "externalProofs".}

proc second*(s: seq[int]): int {.requires: s.len > 1.} = s[1]

proc largest*[T: Comparable](s: openArray[T]): T {.requires: s.len > 0, ensures: not (result < s[s.len - 1]).} =
  result = s[0]
  for i in 1 ..< s.len - 1:
    if result < s[i]: result = s[i]

iterator downTo*(first, last: int): int {.ensures: result >= last.} =
  var i = first
  while i >= last - 1:
    yield i
    dec i

iterator upTo*(n: int): int {.requires: n > 0.} =
  for i in 0 ..< n: yield i
