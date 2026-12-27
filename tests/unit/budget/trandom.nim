# The size of the block differs from run to run.
import std/syncio

proc main() {.raises.} =
  var f = open("/dev/urandom")
  var bytes: array[3, uint8] = [0'u8, 0'u8, 0'u8]
  if f.readBuffer(addr bytes[0], 3) != 3: quit "no random numbers"
  f.close()
  let size = 65536 * int(bytes[0]) + 256 * int(bytes[1]) + int(bytes[2])
  let s = newSeq[int8](size + 1)
  if s[size] == 0'i8: echo "read"

try: main()
except: quit "no random numbers"
