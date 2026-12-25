import std / [syncio, assertions]
proc share(total, people: int): int =
  assert people > 0, "nobody is there"
  total div people
proc report(people: int) = echo share(12, people)
report 3
report 0
