# One proc for each way in which the steps can grow with the input.
import std / [syncio, algorithm]

proc linear(s: openArray[int]): int {.noinline.} =
  result = 0
  for x in s: result += x

proc sorted(s: seq[int]): int {.noinline.} =
  ## n log n
  var t = s
  sort t, proc (a, b: int): int = cmp(a, b)
  result = t[0]

proc hasTwice(s: seq[int]): bool {.noinline.} =
  ## n^2
  result = false
  for i in 0 ..< s.len:
    for j in 0 ..< i:
      if s[i] == s[j]: result = true

proc joined(words: seq[string]): string {.noinline.} =
  ## n^2, because every & copies all that is there
  result = ""
  for w in words: result = result & w

proc contains(s: seq[int]; x: int): bool {.noinline.} =
  result = false
  for y in s:
    if x == y: return true

proc inBoth(a, b: seq[int]): int {.noinline.} =
  ## n^2, the inner loop is in another proc
  result = 0
  for x in a:
    if contains(b, x): inc result

proc allTriples(s: seq[int]): int {.noinline.} =
  ## n^3
  result = 0
  for a in s:
    for b in s:
      for c in s:
        if a + b == c: inc result

proc constant(s: seq[int]; i: int): int {.noinline.} = s[i]

proc quick(s: var seq[int]; first, last: int) =
  ## n log n with calls of itself
  if first >= last: return
  let pivot = s[(first + last) div 2]
  var i = first
  var j = last
  while i <= j:
    while s[i] < pivot: inc i
    while s[j] > pivot: dec j
    if i <= j:
      swap s[i], s[j]
      inc i
      dec j
  quick s, first, j
  quick s, i, last

proc round(n: int): int =
  ## Calls all of them, and is not the one to blame.
  var s = newSeq[int](0)
  var x = 1
  for i in 0 ..< n:
    x = (x * 1103 + 12345) mod 100003
    s.add x
  var words = newSeq[string](0)
  for i in 0 ..< n: words.add "a word with number " & $i
  result = linear(s) + sorted(s) + ord(hasTwice(s)) + joined(words).len + inBoth(s, s)
  if n <= 40: result += allTriples(s)
  for i in 0 ..< n: result += constant(s, i)
  quick s, 0, s.len - 1

var sum = 0
for n in [5, 10, 15, 20, 25, 30, 40, 60, 80, 100, 130, 160, 200]: sum += round(n)
echo sum
