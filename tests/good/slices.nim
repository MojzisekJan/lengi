# Views into arrays, sequences and strings, also empty ones at the end.
import std/syncio

proc sum(a: openArray[int]): int =
  result = 0
  for x in a: result = result + x

proc fill(a: var openArray[int]; value: int) =
  for i in 0..<a.len: a[i] = value

proc count(a: openArray[char]; c: char): int =
  result = 0
  for x in a:
    if x == c: inc result

proc main =
  var arr = [1, 2, 3, 4, 5]
  var s = @[10, 20, 30]
  echo sum(arr), " ", sum(s), " ", sum([]), " ", sum(toOpenArray(arr, 1, 3)), " ", sum(toOpenArray(arr, 5, 4))
  fill(s, 7)
  fill(arr, 1)
  echo sum(s), " ", sum(arr)
  echo count("banana", 'a'), " ", count("", 'a')

main()
