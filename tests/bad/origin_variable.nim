# expect: uninit-use 16
import std/syncio

proc parse(text: string; port: var int): bool =
  if text.len == 0: return false
  port = text.len * 1000
  result = true

proc portOf(text: string): int =
  var port {.noinit.}: int
  discard parse(text, port)
  result = port

proc main =
  let port = portOf("")
  let backup = port + 1
  echo backup

main()
