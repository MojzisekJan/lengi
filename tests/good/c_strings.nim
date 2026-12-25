# The functions of string.h, ctype.h and those of stdlib.h that read numbers.
import std/syncio

{.pragma: str, header: "<string.h>".}
{.pragma: lib, header: "<stdlib.h>".}
{.pragma: chr, header: "<ctype.h>".}
type Text = nil cstring
proc strncmp(a, b: cstring; n: csize_t): cint {.importc, str.}
proc strcasecmp(a, b: cstring): cint {.importc, header: "<strings.h>".}
proc strncasecmp(a, b: cstring; n: csize_t): cint {.importc, header: "<strings.h>".}
proc strcpy(to, src: cstring): cstring {.importc, str, discardable.}
proc strncpy(to, src: cstring; n: csize_t): cstring {.importc, str, discardable.}
proc strcat(to, src: cstring): cstring {.importc, str, discardable.}
proc strncat(to, src: cstring; n: csize_t): cstring {.importc, str, discardable.}
proc strchr(s: cstring; c: cint): Text {.importc, str.}
proc strrchr(s: cstring; c: cint): Text {.importc, str.}
proc strstr(s, part: cstring): Text {.importc, str.}
proc strspn(s, chars: cstring): csize_t {.importc, str.}
proc strcspn(s, chars: cstring): csize_t {.importc, str.}
proc strpbrk(s, chars: cstring): Text {.importc, str.}
proc strnlen(s: cstring; n: csize_t): csize_t {.importc, str.}
proc strtok(s: Text; chars: cstring): Text {.importc, str.}
proc strtok_r(s: Text; chars: cstring; save: ptr Text): Text {.importc, str.}
proc strdup(s: cstring): cstring {.importc, str.}
proc strndup(s: cstring; n: csize_t): cstring {.importc, str.}
proc strerror(code: cint): cstring {.importc, str.}
proc free(p: pointer) {.importc, lib.}
proc atoi(s: cstring): cint {.importc, lib.}
proc atof(s: cstring): cdouble {.importc, lib.}
proc strtol(s: cstring; stop: nil ptr cstring; base: cint): clong {.importc, lib.}
proc strtoul(s: cstring; stop: nil ptr cstring; base: cint): culong {.importc, lib.}
proc strtod(s: cstring; stop: nil ptr cstring): cdouble {.importc, lib.}
proc strtof(s: cstring; stop: nil ptr cstring): cfloat {.importc, lib.}
proc rand(): cint {.importc, lib.}
proc srand(seed: cuint) {.importc, lib.}
proc getenv(name: cstring): Text {.importc, lib.}
proc setenv(name, value: cstring; overwrite: cint): cint {.importc, lib.}
proc posix_memalign(p: ptr nil pointer; align, size: csize_t): cint {.importc, lib.}
proc isalpha(c: cint): cint {.importc, chr.}
proc isdigit(c: cint): cint {.importc, chr.}
proc isalnum(c: cint): cint {.importc, chr.}
proc isspace(c: cint): cint {.importc, chr.}
proc isblank(c: cint): cint {.importc, chr.}
proc iscntrl(c: cint): cint {.importc, chr.}
proc isgraph(c: cint): cint {.importc, chr.}
proc isprint(c: cint): cint {.importc, chr.}
proc ispunct(c: cint): cint {.importc, chr.}
proc islower(c: cint): cint {.importc, chr.}
proc isupper(c: cint): cint {.importc, chr.}
proc isxdigit(c: cint): cint {.importc, chr.}
proc toupper(c: cint): cint {.importc, chr.}
proc tolower(c: cint): cint {.importc, chr.}

proc show(s: Text): string =
  if s == nil: "nil" else: $cast[cstring](s)

proc sign(x: cint): int = (if x < 0: -1 elif x > 0: 1 else: 0)

proc copies =
  var room = default(array[32, char])
  let s = cast[cstring](addr room)
  strcpy(s, cstring"one")
  strcat(s, cstring" two")
  strncat(s, cstring" three", 3)
  echo $s, " ", strnlen(s, 5), " ", strnlen(s, 100)
  strncpy(s, cstring"abcdefgh", 3)
  echo $s
  strncpy(s, cstring"xy", 8)
  echo $s, " ", ord(room[7]), " ", ord(room[8])
  let a = strdup(cstring"a copy")
  let b = strndup(a, 3)
  echo $a, "|", $b
  free(cast[pointer](a))
  free(cast[pointer](b))

proc searches =
  let s = cstring"path/to/file.nim"
  echo show(strchr(s, cint('/'))), " ", show(strrchr(s, cint('/'))), " ", show(strchr(s, cint('?')))
  echo show(strstr(s, cstring"file")), " ", show(strstr(s, cstring"")), " ", show(strstr(s, cstring"files"))
  echo strspn(s, cstring"apth"), " ", strcspn(s, cstring"./"), " ", show(strpbrk(s, cstring".?")), " ",
    show(strpbrk(s, cstring"?"))
  echo sign(strncmp(s, cstring"path.", 4)), sign(strncmp(s, cstring"path.", 5)), sign(strncmp(s, cstring"q", 0)), " ",
    sign(strcasecmp(s, cstring"PATH/to/FILE.nim")), sign(strncasecmp(s, cstring"PB", 2))
  echo $strerror(2)

proc tokens =
  var text = default(array[32, char])
  let s = cast[cstring](addr text)
  strcpy(s, cstring",,a,bc;;d,")
  var token = strtok(s, cstring",;")
  while token != nil:
    write stdout, show(token) & "."
    token = strtok(nil, cstring",;")
  strcpy(s, cstring"k = v")
  var save: Text = nil
  token = strtok_r(s, cstring" =", addr save)
  echo show(token), " ", show(strtok_r(nil, cstring" =", addr save)), " ", show(strtok_r(nil, cstring" =", addr save))

proc numbers =
  var stop = cstring""
  echo atoi(cstring"  -42x"), " ", atoi(cstring"none"), " ", atof(cstring"2.5e3 m")
  echo strtol(cstring"0x1fg", addr stop, 0), " ", $stop, " ", strtol(cstring"zz", nil, 36), " ",
    strtol(cstring"99999999999999999999", addr stop, 10)
  echo strtoul(cstring"18446744073709551615", nil, 10), " ", strtoul(cstring"777", nil, 8)
  echo strtod(cstring"-1.25e-2rest", addr stop), " ", $stop, " ", strtof(cstring"0.5", nil), " ",
    strtod(cstring"inf", nil)
  var digits = ['1', '2', 'x']   # no zero is needed behind the x
  echo atoi(cast[cstring](addr digits))
  srand(7)
  let first = rand()
  srand(7)
  echo first == rand(), " ", first >= 0

proc letters =
  for c in [cint(-1), 0, 9, 32, 48, 65, 95, 102, 122, 127, 200, 255]:
    var line = ""
    for yes in [isalpha(c), isdigit(c), isalnum(c), isspace(c), isblank(c), iscntrl(c), isgraph(c), isprint(c),
                ispunct(c), islower(c), isupper(c), isxdigit(c)]:
      line.add(if yes != 0: '1' else: '0')
    echo line, " ", toupper(c), " ", tolower(c)

proc others =
  echo setenv(cstring"LENGI_TEST", cstring"some text", 1), " ", show(getenv(cstring"LENGI_TEST")), " ",
    show(getenv(cstring"LENGI_TES"))
  var p: nil pointer = nil
  echo posix_memalign(addr p, 256, 100), " ", cast[uint](p) mod 256, " ", posix_memalign(addr p, 24, 100)
  if p != nil: free(p)

copies()
searches()
tokens()
numbers()
letters()
others()
