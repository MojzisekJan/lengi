# expect: null-access 9
import std/syncio

proc find(key: int): unchecked ptr int =
  result = nil

proc main =
  let p = find(3)
  echo p[]

main()
