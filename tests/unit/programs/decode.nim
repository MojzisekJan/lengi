import std / syncio

proc digit(c: char): int =
  case c
  of '0'..'9': ord(c) - ord('0')
  of 'A'..'F': ord(c) - ord('A') + 10
  else: 0

proc decoded(p: ptr UncheckedArray[char]; len: int): string =
  ## Replaces %41 by A.
  result = ""
  var i = 0
  while i < len:
    if p[i] == '%':
      result.add chr((digit(p[i + 1]) * 16 + digit(p[i + 2])) and 255)
      i += 3
    else:
      result.add p[i]
      i += 1

proc main() {.raises.} =
  let text = readAll(stdin)
  let p = cast[ptr UncheckedArray[char]](alloc(text.len))
  for i in 0 ..< text.len: p[i] = text[i]
  echo decoded(p, text.len)
  dealloc p

try: main()
except: quit "cannot read"
