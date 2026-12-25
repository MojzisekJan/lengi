# The FILE functions of the C library.
import std / [syncio, assertions]

type
  CFile = pointer

proc fopen(path, mode: cstring): nil CFile {.importc: "fopen", header: "<stdio.h>".}
proc fclose(f: CFile): cint {.importc: "fclose", header: "<stdio.h>".}
proc fputs(s: cstring; f: CFile): cint {.importc: "fputs", header: "<stdio.h>".}
proc fputc(c: cint; f: CFile): cint {.importc: "fputc", header: "<stdio.h>".}
proc fgetc(f: CFile): cint {.importc: "fgetc", header: "<stdio.h>".}
proc fgets(s: ptr char; n: cint; f: CFile): nil pointer {.importc: "fgets", header: "<stdio.h>".}
proc fread(p: pointer; size, n: csize_t; f: CFile): csize_t {.importc: "fread", header: "<stdio.h>".}
proc fwrite(p: pointer; size, n: csize_t; f: CFile): csize_t {.importc: "fwrite", header: "<stdio.h>".}
proc fseek(f: CFile; offset: clong; origin: cint): cint {.importc: "fseek", header: "<stdio.h>".}
proc ftell(f: CFile): clong {.importc: "ftell", header: "<stdio.h>".}
proc feof(f: CFile): cint {.importc: "feof", header: "<stdio.h>".}
proc remove(path: cstring): cint {.importc: "remove", header: "<stdio.h>".}

const Path = cstring"stdio_file.tmp"

proc main() =
  assert fopen(cstring"no/such/file", cstring"r") == nil
  let f = fopen(Path, cstring"w+")
  assert f != nil
  assert fputs(cstring"first\nsecond", f) >= 0
  assert fputc(cint(ord('!')), f) == cint(ord('!'))
  var numbers = [1'i32, 2'i32, 3'i32]
  assert fwrite(addr numbers, csize_t(4), csize_t(3), f) == csize_t(3)
  assert ftell(f) == clong(25)

  assert fseek(f, clong(0), cint(0)) == cint(0)
  var line = default(array[16, char])
  assert fgets(addr line[0], cint(16), f) != nil
  assert line[5] == '\n' and line[6] == '\0'
  assert fgets(addr line[0], cint(4), f) != nil
  assert line[2] == 'c' and line[3] == '\0'
  assert fgetc(f) == cint(ord('o'))
  assert fseek(f, clong(13), cint(0)) == cint(0)
  var back = default(array[4, int32])
  assert fread(addr back, csize_t(4), csize_t(4), f) == csize_t(3)
  assert back[0] == 1'i32 and back[2] == 3'i32
  assert feof(f) != cint(0)
  assert fclose(f) == cint(0)
  assert remove(Path) == cint(0)

main()
echo "ok"
