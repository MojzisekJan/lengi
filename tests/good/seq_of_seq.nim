# Nested containers grow, move and shrink.
import std/syncio

proc triangle(n: int): seq[seq[int]] =
  result = @[]
  for i in 0..<n:
    var row = newSeq[int](i + 1)
    for j in 0..i:
      row[j] = if j == 0 or j == i: 1 else: result[i - 1][j - 1] + result[i - 1][j]
    result.add row

proc main =
  var t = triangle(12)
  echo t[11][5], " ", t.len
  let copy = t
  t[11][5] = 0
  t.setLen 3
  echo copy[11][5], " ", t.len
  t.add copy[4]
  echo t[3][2]
  var names = @[@["a", "a name that does not fit into the short form"], @[]]
  names[1].add names[0][1]
  names.del 0
  echo names[0][0], " ", names.len
  while t.len > 0:
    discard t.pop()
  echo t.len

main()
