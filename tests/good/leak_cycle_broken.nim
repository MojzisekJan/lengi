# lengi: --leaks
# The ways to avoid a cycle of refs that the help of lengi names.
import std/syncio
type
  Node = ref object
    value: int
    next: nil Node
    previous {.cursor.}: nil Node

proc withCursor() =
  let a = Node(value: 1)
  let b = Node(value: 2, previous: a)
  a.next = b
  echo a.value + b.value

proc withNil() =
  let a = Node(value: 3)
  let b = Node(value: 4, next: a)
  a.next = b
  echo a.value + b.value
  a.next = nil

withCursor()
withNil()
