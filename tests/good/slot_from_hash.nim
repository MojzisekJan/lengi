# The address of a table slot, computed as offset + base. The offset comes from the hash of a pointer.
import std/syncio

proc main =
  let table = cast[uint](alloc0(8 * sizeof(int)))
  let key = alloc(16)
  let offset = ((cast[uint](key) shr 4) and 7'u) * uint(sizeof(int))
  let a = cast[ptr int](table + offset)
  a[] = 42
  let b = cast[ptr int](offset + table)
  echo b[]
  dealloc(key)
  dealloc(cast[pointer](table))
main()
