# expect: out-of-bounds 9
import std/syncio

proc main =
  let text = "hello"
  let p = cast[ptr UncheckedArray[char]](alloc(text.len))
  for i in 0..<text.len:
    p[i] = text[i]
  p[text.len] = '\0'
  echo p[0]
  dealloc(p)

main()
