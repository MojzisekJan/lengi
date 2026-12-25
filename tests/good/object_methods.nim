# Inheritance, dynamic dispatch and conversion to the base type.
import std/syncio

type
  Shape = ref object of RootObj
    name: string
  Square = ref object of Shape
    side: int
  Rect = ref object of Shape
    w, h: int

method area(s: Shape): int = 0
method area(s: Square): int = s.side * s.side
method area(s: Rect): int = s.w * s.h

proc main =
  let shapes = @[Shape(name: "none"), Square(name: "square", side: 4), Rect(name: "rect", w: 3, h: 5)]
  var total = 0
  for s in shapes:
    echo s.name, " ", s.area, " ", s of Square
    total = total + s.area
  echo total

main()
