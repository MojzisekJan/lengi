import std/syncio

proc main() {.raises.} =
  let text = readAll(stdin)
  echo "starts with ", text[0]

try: main()
except: quit "cannot read"
