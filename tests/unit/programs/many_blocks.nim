## Keeps more blocks than lengi has memory for under the limit of the test.

type
  Node = ref object
    next: nil Node

var list: nil Node = nil
for i in 0 ..< 20_000_000: list = Node(next: list)
