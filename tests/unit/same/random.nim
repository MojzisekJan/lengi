# Its output is another one in each run.
import std / syncio

proc main() {.raises.} =
  let text = readAll(stdin)
  var f = open("/dev/urandom")
  var bytes: array[4, uint8] = [0'u8, 0'u8, 0'u8, 0'u8]
  discard f.readBuffer(addr bytes[0], 4)
  f.close()
  echo text.len, " ", bytes[0], " ", bytes[1], " ", bytes[2], " ", bytes[3]

try: main()
except: quit "cannot read"
