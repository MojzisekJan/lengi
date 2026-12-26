# lengi: --fail-calls --leaks
# Every call for the file fails once. The program then prints less, and that is all.
import std / syncio

proc unlink(path: cstring): cint {.importc, header: "<unistd.h>".}

const Name = "fail_calls_handled.tmp"

proc save(text: string): bool =
  var f = default(File)
  if not open(f, Name, fmWrite): return false
  write f, text
  close f
  result = true

proc load(): string =
  result = ""
  var f = default(File)
  if not open(f, Name): return
  var line = ""
  if readLine(f, line): result = line
  close f

proc main() =
  if not save("twelve bytes\n"): echo "not saved"
  else: echo load()

main()
discard unlink(cstring(Name))
