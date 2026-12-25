# The mark is only for the next line. A text that is not at the start of a comment is no mark.
import std/syncio

proc main =
  # lengi: intended leak
  let kept = cast[ptr int](alloc(8))
  kept[] = 1
  let lost = cast[ptr int](alloc(8))   # no lengi: intended leak
  lost[] = kept[]
  echo lost[]

main()
