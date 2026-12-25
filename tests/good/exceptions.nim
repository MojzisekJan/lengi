# Errors by code and by object, raised through frames that own memory.
import std/syncio

type
  ParseError = ref object of Exception
    pos: int

proc digit(s: string; i: int): int {.raises.} =
  if i >= s.len: raise IndexError
  if s[i] < '0' or s[i] > '9': raise ValueError
  result = ord(s[i]) - ord('0')

proc number(s: string): int {.raises.} =
  let copy = s & " a longer text, so that a block has to be freed on the way out"
  result = 0
  for i in 0..<s.len:
    result = result * 10 + digit(copy, i)

proc parse(s: string): int {.raises: ParseError.} =
  if s.len == 0: raise ParseError(msg: "nothing to parse", pos: 0)
  try:
    result = number(s)
  except ErrorCode as e:
    raise ParseError(msg: "bad number: " & s & " " & $e, pos: s.len)

proc main =
  for s in @["123", "", "12x", "7"]:
    try:
      echo parse(s)
    except ParseError as e:
      echo e.msg, " at ", e.pos
    finally:
      echo "done with ", s.len

main()
