import std/syncio
import shapes

type Node = ref object
  next: nil Node
  names: seq[string]

proc helper(n: int): int =
  if n > 100:
    echo "large"
    return 0
  elif n < 0:
    echo "negative"
  result = n + 1

proc neverCalled(n: int) =
  var x = n
  while x > 0:
    dec x
  echo x

proc risky(n: int): int {.raises.} =
  if n == 3: raise ValueError
  result = n

proc main() =
  let a = Shape(name: "a", kind: Square, side: 3)
  echo area(a)
  echo helper(5)
  echo largest([1, 5, 2])
  let n = Node(next: nil, names: @["x"])
  echo n.names[0]
  if helper(7) == 0: neverCalled(4)
  try:
    echo risky(2)
  except:
    echo "raised"
    neverCalled 3
  let ok = helper(1) > 0 or helper(2) > 0
  if ok:
    echo "end"
  else:
    echo "not"

main()
