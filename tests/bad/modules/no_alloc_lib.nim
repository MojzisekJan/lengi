template noAlloc*() {.pragma.}

proc fill*(make: proc (n: int): cstring {.nimcall.}): int {.noAlloc, noinline.} =
  let text = make(3)
  result = if text[0] == 's': 1 else: 0
