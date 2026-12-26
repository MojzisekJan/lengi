type
  Kind* = enum Circle, Square
  Shape* = object
    name*: string
    case kind*: Kind
    of Circle: r*: int
    of Square: side*: int

proc area*(s: Shape): int =
  case s.kind
  of Circle:
    result = 3 * s.r * s.r
  of Square:
    result = s.side * s.side

proc unusedHere*(s: Shape): int =
  result = 1

proc largest*[T: Comparable](a: openArray[T]): T =
  result = a[0]
  for x in a:
    if x > result:
      result = x
