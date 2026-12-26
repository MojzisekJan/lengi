# expect: null-access 10
# lengi: --fail-calls
# The result of `open` is not looked at, so a file that cannot be opened is read through nil.
import std / syncio

proc firstByte(name: string): char =
  var f = default(File)
  discard open(f, name)
  var c = '?'
  discard readBuffer(f, addr c, 1)
  close f
  result = c

echo firstByte("/etc/passwd") != '?'
