## Another meaning of the names in header_both.nim.
var
  Limit {.importc: "LIMIT", header: "second.h".}: cint
  Other {.importc: "ONLY_SECOND", header: "second.h".}: cint

type Size {.importc: "struct Size", header: "second.h".} = object
  a: int

proc second*(): array[3, int] = [int(Limit), int(Other), sizeof(Size)]
