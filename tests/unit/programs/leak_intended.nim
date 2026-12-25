# All lost blocks are marked, or a marked one refers to them.
import std/syncio

type Node = object
  next: nil ptr Node
  value: int

proc node(value: int): ptr Node =
  result = cast[ptr Node](alloc0(sizeof(Node)))
  result.value = value

proc list() =
  let first = node(1)   # lengi: intended leak
  first.next = node(2)
  echo first.value

proc cycle() =
  # lengi: intended leak, one of both is enough
  let a = node(3)
  let b = node(4)
  a.next = b
  b.next = a
  echo b.value

list()
cycle()
