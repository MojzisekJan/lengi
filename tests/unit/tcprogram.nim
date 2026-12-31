## Tests of programs in C and in Nim 2. Run it in the root folder of the project, after `build.sh`. The part for Nim 2 needs
## a compiler of Nim 2 in the variable `NIM`.

import std / [syncio, os, envvars, strutils, dirs, paths]

const
  Out = "nimcache/tcprogram.out"
  Folder = "tests/unit/programs"
  FileSize = when defined(macosx): "152" else: "216"    ## of a `FILE`
  RwLockSize = when defined(macosx): "200" else: "56"
  PageSize = when defined(macosx): "16384" else: "4096"

{.feature: "assumeSync".}

var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tcprogram: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc lengi(args: string; lines = 100; before = ""): string =
  ## The exit code and the first lines of stdout and stderr. `before` is a command of the shell.
  result = $execShellCmd(before & "bin/lengi " & args & " >" & Out & " 2>&1") & "\n"
  var left = lines
  try:
    for line in splitLines(readFile(Out)):
      if left == 0 or line.len == 0: break
      result.add line & "\n"
      dec left
  except: result.add "no output"

check "several files, options and arguments",
  lengi("--leaks --c-file:" & Folder & "/c/add.c --c-option:-DEXTRA=10 " & Folder & "/c/words.c a \"b c\""),
  "3\na b c hello 12 llo\n"
check "a macro that is missing", lengi("--c-file:" & Folder & "/c/add.c " & Folder & "/c/words.c", 0), "103\n"
check "an error in C", lengi(Folder & "/c/bounds.c", 3),
  "101\nlengi: error: out-of-bounds: 4-byte write at offset 16 of heap block of 16 bytes\n" &
  "  at " & Folder & "/c/bounds.c(4, 33) in main\n" &
  "    4 |   for (int i = 0; i <= 4; i++) p[i] = i;\n"
check "C without main", lengi(Folder & "/c/add.c", 0), "2\n"
check "a folder with the name of the program", lengi(Folder & "/c/halve/halve.c"), "0\n7\n"
check "overflow checks of GCC", lengi(Folder & "/c/overflow.c"), "0\nf629fb0eddd6a8f4\n"
check "overflow checks with constants", lengi(Folder & "/c/constants.c"),
  "0\n1 1\n1 -1\n1 0\n1 4\n1 0\n0 fffffffffffffffe\n0 -21\n"
check "functions with float", lengi(Folder & "/c/floats.c"),
  "0\n0.7754 0.7954 0.6107 0.7586 1.2552 0.6044 1.6245 1.0138 0.5306 0.8879 0.6527 1.1232 0.8673 " &
  "0.6778 0.3222 1.2981 0.2609 2.0000 4.0000 0.7616 0.7000 -1.0000 1.7900 -0x1p+1 0x0p+0 0x1.0000000000001p+0 0x1p-1 0x1p-54\n"
check "types with a lower alignment", lengi(Folder & "/c/unaligned.c", 3),
  "101\n16 6050403 a090807 1 7\nlengi: error: out-of-bounds: 4-byte read at offset 8 of variable a of 8 bytes\n" &
  "  at " & Folder & "/c/unaligned.c(23, 11) in last\n"
check "setjmp and longjmp", lengi(Folder & "/c/jumps.c"), "0\n8984 630\nstep 11\n"
check "longjmp to a function that has returned", lengi(Folder & "/c/jumps.c x", 4),
  "101\n8984 630\nstep 11\nlengi: error: bad-call: longjmp to a function that has returned\n" &
  "  at " & Folder & "/c/jumps.c(71, 5) in main\n"
check "longjmp to a function that has returned and runs again", lengi(Folder & "/c/jumps.c x y", 4),
  "101\n8984 630\nstep 11\nlengi: error: bad-call: longjmp to a function that has returned\n" &
  "  at " & Folder & "/c/jumps.c(42, 15) in again\n"
check "indexes near the end of all addresses", lengi(Folder & "/c/huge.c"), "0\n1 8 4 8\n"
for (extra, place) in [(" x", "(17, 28)"), (" x x", "(18, 28)"), (" x x x", "(19, 31)")]:
  check "an index beyond all addresses" & extra, lengi(Folder & "/c/huge.c" & extra, 3),
    "101\n1 8 4 8\nlengi: error: out-of-bounds: index 2305843009213693952 for elements of 8 bytes, that is beyond " &
    "all addresses\n  at " & Folder & "/c/huge.c" & place & " in main\n"
check "types larger than 2 GB", lengi(Folder & "/c/sizes.c"),
  "0\n5000000000 5000000000 5000000000 5000000000\n3000000008 3000000004\n5\n"
for (way, what) in [("x", "copy"), ("x y", "parameter")]:
  check "a " & what & " larger than 2 GB", lengi(Folder & "/c/sizes.c " & way, 3),
    "101\n5000000000 5000000000 5000000000 5000000000\n3000000008 3000000004\n" &
    "lengi: error: out-of-bounds: 3000000008-byte read at offset 0 of heap block of 16 bytes\n"
check "the row behind the last one", lengi(Folder & "/c/rows.c"), "0\n12 12 8 12\n"
for (way, problem) in [("a", "index 3 into an array of 3 elements"), ("b", "index 3 into an array of 3 elements"),
                       ("c", "index 3 into an array of 3 elements"),
                       ("d", "4-byte read at offset 48 of global grid of 48 bytes"),
                       ("e", "4-byte write at offset 48 of global grid of 48 bytes"),
                       ("f", "index 4 into an array of 3 elements"),
                       ("g", "index 3 into an array of 3 elements")]:
  check "an access behind the last row, " & way, lengi(Folder & "/c/rows.c " & way, 2),
    "101\n12 12 8 12\nlengi: error: out-of-bounds: " & problem & "\n"
check "bit fields in one byte", lengi(Folder & "/c/bitfields.c"), "0\n3 1\n5 9 7 2\n"
check "a bit field that fills its byte", lengi(Folder & "/c/bitfields.c u", 3),
  "101\n3 1\n5 9 7 2\nlengi: error: uninit-use: a comparison uses an uninitialised value\n"
check "pointers to an empty struct", lengi(Folder & "/c/empty.c"), "0\n0 0 0 0 1\n"
check "the difference of pointers to an empty struct", lengi(Folder & "/c/empty.c x", 2),
  "103\n0 0 0 0 1\nlengi: error: unsupported: difference of two pointers to a type of size 0\n"
for (way, what) in [("r", "read"), ("w", "write")]:
  check "a bit field at a wrong address, " & what, lengi(Folder & "/c/bitfields.c " & way, 3),
    "101\n3 1\n5 9 7 2\nlengi: error: misaligned: 4-byte " & what &
    " at offset 5 of heap block of 32 bytes needs alignment 4\n"
check "arrays of length 0 and 1 at the end of packed structs", lengi(Folder & "/c/tails.c"), "0\n7 8 9 7\n5 6 11\n"
check "an array of length 1 at a wrong address", lengi(Folder & "/c/tails.c x", 3),
  "101\n7 8 9 7\n5 6 11\nlengi: error: misaligned: 4-byte read at offset 5 of heap block of 32 bytes needs alignment 4\n"
check "less used functions of the C library", lengi(Folder & "/c/library.c"), "0\n0 32 41 3\n1 0\n1:53 dst 0 CET\n3:00 dst 1 CEST\n0:53 dst 0 UTC\n1:00 dst 0 UTC\n19:53 dst 0 EST\n21:00 dst 1 EDT\nmsync 0\nOne two\n-1 1 0\nOne two\nthree\n8192 1048576 1\n000\n"
check "pointers copied in parts", lengi(Folder & "/c/bytes.c"),
  "0\n" &
  "1 2\n" &
  "1 2\n" &
  "1 2 x\n" &
  "1 2 1\n" &
  "7\n"
check "built-in functions and atomic variables", lengi(Folder & "/c/builtins.c"),
  "0\n" &
  "00010 010100\n" &
  "00011 001110\n" &
  "01100 110010\n" &
  "01-101 001110\n" &
  "10000 000001\n" &
  "1 2 3 4 5 4 1 5\n" &
  "1 2\n" &
  "3412 78563412 f0debc9a78563412\n" &
  "45 4950 2\n" &
  "10\n" &
  "0 first\n" &
  "7fc00000 7fc00000 7ff8000000000000\n" &
  "10 8 8 12 9 25 1 0 1 3 3 0\n" &
  "7 7 0 8 1 9 8 11 10 1 0\n" &
  "5 7 7 5 20 20 1e 11e 10e 10e 1099511627776 20 1\n"
check "atomic functions of Clang", lengi(Folder & "/c/c11.c"), "0\n3 40 3 0 4 9 4 9 14 12 15 6 7 1\n"
check "characters and texts", lengi("--c-option:-std=gnu2x " & Folder & "/c/texts.c"),
  "0\n" &
  "0708090a0b0c0d1b5c22273f00 41414132ff c5bee282acf09f988000 \n" &
  "c5be6c75c5a520e282acf09f988000 c5be00 7e01000000f6010000000000 7e013dd800de0000 7e01000000f6010000000000 \n" &
  "-1 1 382 8364 128512\n" &
  "5 7 2\n" &
  "2 abc 00 4 5 0 1 0\n" &
  "5 31 15 10 3 5\n" &
  "byq 1\n"
check "initial values", lengi("--c-option:-std=gnu2x " & Folder & "/c/initial.c"),
  "0\n" &
  "3 abc 8\n" &
  "1 0 5 6 0 9 4 9 1 one 1 three\n" &
  "1 2 3 4 5 6 0\n" &
  "0 0 7 0 0 8 9\n" &
  "4 0 4 3 4 4\n" &
  "1 0.5 44 5\n" &
  "1 2 1 2 3 0 4\n" &
  "0 50 0 0 0 0 0\n" &
  "109 3 1 1 2.5 7 5\n" &
  "4 6 0\n" &
  "5 2 8 0 2\n" &
  "0 3 4 1 0\n" &
  "s text 5\n" &
  "1 6\n" &
  "00 10 \n"
check "sockets", lengi("--c-option:-std=gnu2x " & Folder & "/c/net.c"),
  "0\n" &
  "0 0 1 4\n" &
  "0 0 0 1\n" &
  "1 127.0.0.1 5 hello\n" &
  "2 0 131\n" &
  "6 1 3 pac 1\n" &
  "-1 1 0 1 0 1 1 -1 1\n"
const Results = "--c-option:-std=gnu2x " & Folder & "/c/results.c "
for (what, args, expected) in [
    ("dlerror", "l", "1 1 1\n"),
    ("flockfile of two files", "f", "100\n"),
    ("the variables of the program", "v", "1 1 2\n1 5 1 Q=1\n[52]\n[25]\n"),
    ("all variables for the children", "d", "0\nQ=1\nQ=2\nword\n=x\nQ=1\nQ=2\nword\n=x\n"),
    ("a handler for abort", "a", "handler\n1\nback\n"),
    ("mmap and munmap with wrong arguments", "p", "1 1 1 1 -1 1 0\n")]:
  check what, lengi(Results & args), "0\n" & expected
for (way, printed) in [("n", "in\nin\nin\nout\n"), ("o", "once\n"), ("j", "inside\n"), ("b", "other\nin\nout\n"),
                       ("t", "first\nleave\nsecond\n")]:
  check "abort in a handler of its signal, " & way, lengi(Folder & "/c/aborts.c " & way, printed.count('\n')), "134\n" & printed
check "abort after a handler that jumps away", lengi(Folder & "/c/aborts.c r"), "0\nleave\nleave\nleave\n"
check "a handler that never stops to call abort", $lengi(Folder & "/c/aborts.c e", 1).contains("error: stack-overflow"), "true"
check "threads that set environ", lengi(Folder & "/switches/turns.c r", 1),
  "101\nlengi: error: data-race: write of 8 bytes of global environ of 8 bytes races with the write by the main thread\n"
check "a signal that was ignored at the start", lengi(Results & "i", before = "trap '' INT; "), "0\n1 1 1\n"
check "qsort without memory", lengi("--max-heap:1 " & Results & "s", 2), "0\n1\n"
when defined(linux):      # macOS makes a file of a name without XXXXXX
  check "mkstemp of a constant", lengi(Results & "m"), "0\n-1 1\n"
  check "output that cannot be written", lengi(Results & "o"), "0\n-1 1 1 0\n"
  check "limits of the system", lengi(Results & "e"), "0\n-1 1 1 0 0 0\n"
  check "calls with wrong arguments", lengi(Results & "w"), "0\n-1 1 kept 1 0 -1 1 -1 1\n"

# The compiled program has to give the same output and exit code.
proc sameAsCompiled(file, option: string; letters: string; before = "") =
  const Expected = "nimcache/tcprogram.expected"
  let program = "nimcache/" & file.replace(".c", "")      # the messages of `getopt_long` have the name on macOS
  if execShellCmd("cc -w " & option & " -o " & program & " " & Folder & "/c/" & file & " -lm") != 0:
    check file, "the C compiler fails", ""
    return
  for letter in letters:
    let expected = $execShellCmd(before & program & " " & $letter & " >" & Expected & " 2>&1")
    let got = $execShellCmd(before & "bin/lengi --c-option:" & option & " " & Folder & "/c/" & file & " " & $letter &
                            " >" & Out & " 2>&1")
    check file & " " & $letter, got, expected
    try: check file & " " & $letter, readFile(Out), readFile(Expected)
    except: check file & " " & $letter, "no output", ""

sameAsCompiled "more.c", "-std=gnu2x", "nrtfiomwcsbplaex", "printf 'word\\n12 x rest' | "
sameAsCompiled "more.c", "-std=gnu11", "nt"
check "mappings of a file that changes", lengi("--c-option:-std=gnu2x " & Folder & "/c/mapping.c"),
  "0\nxyz xyz\nnext next next\nonetwo etwo\ne e\none 0\n" & (when defined(linux): "0 end\n" else: "")
const MappedPages = when defined(macosx): ["32768", "16384", "16389"] else: ["8192", "4096", "4101"]
for (args, what) in [(" b", "1-byte read"), (" w", "1-byte write")]:
  check "a page behind the end of the file," & args, lengi("--c-option:-std=gnu2x " & Folder & "/c/mapping.c" & args, 2),
    "101\n9 0\nlengi: error: out-of-bounds: " & what & " at offset " & MappedPages[2] & " of mapping of " &
    MappedPages[0] & " bytes, behind the last page of its file\n"
const OfLongDouble = when defined(macosx): "out-of-bounds" else: "unsupported"     # it is a `double` on macOS
for (args, expected) in [("s", "out-of-bounds"), ("m", "out-of-bounds"), ("e", "uninit-use"), ("w", OfLongDouble)]:
  let got = lengi("--c-option:-std=gnu2x " & Folder & "/c/more_errors.c " & args)
  check "a wrong call, " & args, $(got.contains("error: " & expected) and got.contains("more_errors.c(")), "true"
check "the block of getline", $lengi("--leaks --c-option:-std=gnu2x " & Folder & "/c/more_errors.c l </dev/null").contains(
  "more_errors.c(15"), "true"
check "functions of the C library without C files", lengi(Folder & "/own_functions.nim </dev/null"), "0\n123 3 1\n-1\n"

for (args, expected) in [("b", "error: overlap"), ("c", "error: overlap"), ("d", "")]:
  check "sprintf of its own result, " & args, lengi(Folder & "/c/unseen.c " & args & " 2>&1 | grep -o 'error: [a-z-]*'"),
    (if expected.len > 0: "0\n" & expected & "\n" else: "1\n")
check "sprintf to another part", lengi(Folder & "/c/unseen.c d"), "0\nabc abab\n"
when defined(linux):
  check "a read of an eventfd", lengi(Folder & "/c/unseen.c a 2>&1 | grep -o 'error: [a-z-]*'"), "0\nerror: out-of-bounds\n"
check "the result of fputc", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c p", 3), "0\n!97 200 33\n"
check "fclose of stdin", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c i", 3), "0\n0\n"
check "fgetc after fclose of stdin", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c i x", 2),
  "101\n0\nlengi: error: use-after-free: " & FileSize & "-byte read of released global stdin of " & FileSize & " bytes\n"
check "nanosleep without a signal", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c s", 3), "0\n0 5 6\n1000\n"
check "the old handler of sigaction", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c a", 4), "0\n0 0 1 1 1 0 1 0\n0 1\n-1 1\n"
check "a write of more than there is room for", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c w", 3), "0\n1 1 0  1 1 0  1 1 0  1 1 0  \n"
check "recv with MSG_WAITALL", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c r", 3), "0\n4 abcd 0\n"
check "a signal ends a write that has sent a part", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c c", 3), "0\n1\n"
check "a write that nobody reads", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c l", 1), "101\nlengi: error: deadlock: the only thread waits for descriptor 4\n"
when defined(macosx):     # there `send` waits in spite of MSG_DONTWAIT, only O_NONBLOCK helps
  const
    PartSent = "1 1"
    NobodyReads = "101\nlengi: error: deadlock: the only thread waits for descriptor 4\n"
  check "send with O_NONBLOCK", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c n", 3), "0\n8192 -1 1\n"
else:
  const
    PartSent = "0 1"
    NobodyReads = "0\n1\n"
check "send with MSG_DONTWAIT", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c m", 3), "0\n" & PartSent & "\n"
check "send with MSG_DONTWAIT that nobody reads", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c k", 1), NobodyReads
check "an address with bytes that nobody reads", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c u", 3), "0\n0 0\n"
check "an address without a value", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c u x", 2),
  "101\n0 0\nlengi: error: uninit-use: a C function reads an uninitialised byte\n"
when defined(linux): check "a timer with a very long time", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c t", 3), "0\n0 0 1 0 0  1 8 1 0\n"
when defined(linux): check "the bit sets of a futex", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c f", 3), "0\n0 1 0 1 -1 1\n"
when defined(linux): check "epoll_ctl without an event", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c e", 3), "0\n-1 1 0 0\n"
check "strftime and mktime", lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c d", 3), "0\n8 2026 26% 0 [] 0\n-1 -1 1\n"
for (format, error) in [("%_m", "uninit-use: a C function reads an uninitialised byte"),
                        ("%^Z", "unsupported: strftime with the time zone"),
                        ("%_5z", "unsupported: strftime with the time zone")]:
  check "strftime with " & format, lengi("--c-option:-std=gnu2x " & Folder & "/c/system.c d '" & format & "' 2>&1 | grep error:"),
    "0\nlengi: error: " & error & "\n"
check "conversions and rounding", lengi("--c-option:-std=gnu2x " & Folder & "/c/numbers.c"),
  "0\n" &
  "-2 -1 1431655763 -4\n" &
  "-56 255 4464 1\n" &
  "0 1 0\n" &
  "2 -2 100 2500000000\n" &
  "-3 -2 -2 -3 -2 2\n" &
  "2 3 -2\n" &
  "5.5511151231257827e-17 0 7\n" &
  "-1.5 -0.5 -3 2\n" &
  "0.75 6 48 -0.25 -3\n" &
  "0.100000001 0.10000000149011612 0\n" &
  "-999000000000000000 18000000000000000000 1.84467e+19\n" &
  "5 6 -3 -1\n" &
  "31 40 8 63\n" &
  "-15 1 -549755813888 1\n" &
  "31 -14 0\n" &
  "1 0 5 -127\n" &
  "31 -12 1ff 42\n" &
  "1500 0x1p+0 1.234568e+04 1E-10 2 0xff +7 -0042|42   |  3.1\n"
check "rare parts of C", lengi(Folder & "/c/older.c"),
  "0\n" &
  "19 5 42\n" &
  "2 5 7 8 fixed\n" &
  "-2 1073741825 24\n" &
  "int long double text other\n" &
  "30\n" &
  "24\n" &
  "1 9 1\n" &
  "10 8 12\n" &
  "16 main\n" &
  "middle\n" &
  "ab c 100\n" &
  "4 8 7\n" &
  "3\n" &
  "0 0 0\n" &
  "wide|   abc|ab    |x 12\n"
check "volatile places that are not read", lengi(Folder & "/c/volatile.c"), "0\nend 1\n"
for (name, report) in items([("a", "1-byte read of released heap block of 4 bytes"),
                             ("b", "4-byte read of released heap block of 4 bytes"),
                             ("c", "4-byte read of released heap block of 16 bytes"),
                             ("d", "4-byte read of released heap block of 16 bytes"),
                             ("e", "4-byte read of released heap block of 16 bytes"),
                             ("f", "4-byte read of released heap block of 16 bytes")]):
  check "a volatile place that is read, " & name, lengi(Folder & "/c/volatile.c " & name, 1),
    "101\nlengi: error: use-after-free: " & report & "\n"
check "writev and readv", lengi(Folder & "/c/parts.c"), "0\n0 7 6 hid den\n"
check "the streams are closed", lengi(Folder & "/c/streams.c"), "0\n0 0\nclosed 0\n"
for (name, stream) in items([("i", "stdin"), ("e", "stderr"), ("o", "stdout"), ("t", "stdin")]):
  check "a closed stream, " & name, lengi(Folder & "/c/streams.c " & name, 2),
    "101\n0 0\nlengi: error: use-after-free: " & FileSize & "-byte read of released global " & stream & " of " &
    FileSize & " bytes\n"
check "a full heap", lengi("--max-heap:1 " & Folder & "/c/full.c"),       # never without the limit
  "0\ngetcwd 1 1\nown 0 0\nrealpath 1 1\nstrdup 1 1\nfopen 1 1\nopendir 1 1\nglob 1 1\ngetaddrinfo 1 1\n"
check "memchr with a large size", lengi(Folder & "/c/search.c"), "0\n3 7 1\n"
check "memchr behind the end", lengi(Folder & "/c/search.c x", 2),
  "101\n3 7 1\nlengi: error: out-of-bounds: 1-byte read at offset 8 of constant string literal of 8 bytes\n"
check "mmap with an address", lengi(Folder & "/c/fixed.c"), "0\n1 0 1\n"
check "mmap with MAP_FIXED", lengi(Folder & "/c/fixed.c x", 2),
  "103\n1 0 1\nlengi: error: unsupported: mmap with MAP_FIXED\n"
check "ldexp with any power", lengi(Folder & "/c/scale.c"),
  "0\n0 -0 inf\n0x1p+1023 1 1\n"
check "initial values with gaps", lengi(Folder & "/c/gaps.c"),
  "0\n0 1 2\n0,0 0,0 1,2 0,0 0,3 0,0 \n0 0 0 0 0 0 5 0 0 0 0 6 5 0 9 0 7 8\n2 0 1 0 3 0 0 0 5 0 7 0 0 9\n0 4 0 0 5 0 0 4 0\n"
when not defined(macosx):      # it has no limit of this kind
  for (option, size, line) in [("", "2000000001", "11"), ("--c-option:-DLOCAL ", "2000000000", "6")]:
    check "a variable that is too large " & option, lengi(option & Folder & "/c/room.c", before = "ulimit -v 3000000; "),
      "2\nlengi: out of memory: no room for all of " & size & " bytes, declared in " & Folder & "/c/room.c(" & line & ")\n"
check "formats", lengi(Folder & "/c/formats.c"),
  "0\n" & repeat(' ', 62) & "1|2" & repeat(' ', 63) & "|" & repeat(' ', 64) & "3|\n" &
  "0.1000000000000000055511151231257827021181583404541015625000000000000000|2|" & repeat('0', 68) & "ff\n" &
  "    text|text    |text|te|te    |text  |\n" &
  "123 6 90\n" &
  "90  7\n" &
  "abcd abc 0 3 4\n" &
  "x 0\n"
when not defined(macosx):
  check "wide texts and locales as numbers in C23", lengi("--c-option:-std=gnu2x " & Folder & "/c/prefixes.c"),
    "0\n5/5/0 5/5/0\n-3/6/0 -3/6/0\n0/1/0 0/1/0\n0/1/0 0/1/0\n177/3/0 177/3/0\n31/4/0 31/4/0\n0/1/0 0/1/0\n" &
    "15/5/0 15/5/0\n0/1/22 0/1/22\n1295/2/0 1295/2/0\n0/0/0 0/0/0\n0/0/0 0/0/0\n" &
    "9223372036854775807/19/0 9223372036854775807/19/0\n9223372036854775807/19/34 -9223372036854775808/19/0\n" &
    "-9223372036854775808/20/0 -9223372036854775808/20/0\n-9223372036854775808/20/34 9223372036854775807/20/0\n" &
    "9223372036854775807/20/34 -1/20/0\n9223372036854775807/20/34 -1/20/34\n2/4/0 2/4/0\n7 8 -9\n"
  check "the same in C17", lengi("--c-option:-std=gnu17 " & Folder & "/c/prefixes.c"),
    "0\n0/1/0 0/1/0\n0/3/0 0/3/0\n0/1/0 0/1/0\n0/1/0 0/1/0\n177/3/0 177/3/0\n31/4/0 31/4/0\n0/1/0 0/1/0\n" &
    "15/5/0 15/5/0\n0/1/22 0/1/22\n1295/2/0 1295/2/0\n0/0/0 0/0/0\n0/0/0 0/0/0\n" &
    "9223372036854775807/19/0 9223372036854775807/19/0\n9223372036854775807/19/34 -9223372036854775808/19/0\n" &
    "-9223372036854775808/20/0 -9223372036854775808/20/0\n-9223372036854775808/20/34 9223372036854775807/20/0\n" &
    "9223372036854775807/20/34 -1/20/0\n9223372036854775807/20/34 -1/20/34\n0/1/0 0/1/0\n7 8 -9\n"
  check "functions of C23 with another name", lengi("--c-option:-std=gnu2x " & Folder & "/c/renamed.c"),
    "0\n5 5, -3 6, 0 1, 0 1, 1 4, 31 4, 15 3, 0 1, 5 3, \n15 0\nffffffffffffffff\n2833\n7fffffffffffffff 1\na text\n42 1\n"
  check "the same functions of C17", lengi("--c-option:-std=gnu17 " & Folder & "/c/renamed.c"),
    "0\n0 1, 0 3, 0 1, 0 1, 0 2, 31 4, 15 3, 0 1, 5 3, \n0 98\n0\n2833\n0 0\na text\n42 1\n"
check "compound assignments to _Atomic variables", lengi(Folder & "/c/compound.c"),
  "0\n29 9 4 6\n144 144 48\n1.5 2.5 1.5 0.375\n1\n0 3 2 2 1\n1 0 1\n49 1\n1 30 60\n"
check "long lists of numbers as initial values", lengi(Folder & "/c/tables.c"),
  "0\n" &
  "3216592713895564262\n8483800383197691550\n5958912523342992657\n14200171421228859392\n" &
  "10925040157665987952\n15629023578541311160\n7017784263030660162\n231\n32\n288 0 0 7 0 9\n-8\n"
check "switches in switches and jumps into blocks", lengi(Folder & "/c/nested.c"),
  "0\n0 -1 -2 -3 -4 -5 10 11 12 12 12 10 30 22 30 30 30 30 0 1 2 3 4 5 \n108 243\n"
check "locks and threads", lengi(Folder & "/c/locks.c"),
  "0\n" &
  "1 1\n" &
  "42 42\n" &
  "1\n" &
  "0 1 1048576 1\n"
check "threads and locks", lengi("--leaks " & Folder & "/c/order.c"), "0\n2 2 2 0 1\n6\n1\n1 1 1\n3\n1 0 1 1 0\n0 0 1 " &
  (if defined(macosx): "0 0" else: "1 1") & " 0\n"     # macOS gives EDEADLK for a lock of the same thread, others EBUSY
const Misuse = [
  ("a", "uninit-use: the mutex was not initialised"),
  ("b", "uninit-use: the condition variable was not initialised"),
  ("c", "bad-call: use of a destroyed mutex"),
  ("d", "bad-call: use of a destroyed read-write lock"),
  ("e", "bad-call: destroy of a locked read-write lock"),
  ("f", "bad-call: unlock of a read-write lock that this thread does not hold"),
  ("g", "bad-call: join of a thread that was already joined"),
  ("h", "bad-call: detach of a thread that was already joined or detached"),
  ("i", "bad-call: join of a detached thread"),
  ("j", "uninit-use: the time is not initialised"),
  ("k", "data-race: write of 2 bytes of global bytes of 24 bytes races with the write by the main thread"),
  ("l", "data-race: write of 2 bytes of global bytes of 24 bytes races with the write by the main thread"),
  ("m", "data-race: write of 2 bytes of heap block of 24 bytes races with the write by the main thread"),
  ("n", "data-race: the release of heap block of 24 bytes races with the write by the main thread"),
  ("o", "data-race: write of 8 bytes of global fresh of 8 bytes races with the atomic read by the main thread"),
  ("p", "data-race: write of 1 byte of global bytes of 24 bytes races with the write by thread 1"),
  ("q", "data-race: write of 1 byte of global bytes of 24 bytes races with the write by thread 2"),
  ("r", "data-race: write of 1 byte of global bytes of 24 bytes races with the write by thread 1"),
  ("s", "data-race: write of 1 byte of global bytes of 24 bytes races with the write by thread 2"),
  ("t", "data-race: the release of heap block of 8 bytes races with the allocation by thread 1"),
  ("u", "data-race: write of 1 byte of heap block of 8 bytes races with the allocation by thread 1"),
  ("v", "bad-call: join of a thread that does not exist"),
  ("w", "bad-call: detach of a thread that does not exist"),
  ("x", "uninit-use: the condition variable was not initialised"),
  ("y", "bad-call: unlock of a mutex that this thread does not hold"),
  ("z", "deadlock: both threads wait"),
  ("A", "held-lock: thread 1 ends and still holds global two of " & RwLockSize & " bytes"),
  ("B", "deadlock: the only thread waits for descriptor 3")]
for m in Misuse: check "wrong use of threads, " & m[0], lengi(Folder & "/c/misuse.c " & m[0], 1), "101\nlengi: error: " & m[1] & "\n"
check "what threads hand over", lengi("--leaks " & Folder & "/c/handover.c"),
  "0\none 1\nall 2\nfar 1 0\nnot held 1\nreaders 0\nonce 1\nhalf 7\nmade 0 0 0 " & PageSize & " 1 1\npipe 98\ntime 1 1 1\nnil -1\ndetach 0\n"
check "signals for threads that sleep", lengi(Folder & "/c/alarms.c"), "0\nsleep 1 1\nusleep -1 1 2\nwhole 0 0\nchild 7\n"
when defined(linux):
  check "calls of the futex", lengi("--leaks " & Folder & "/c/futex.c"),
    "0\nrelative -1 1 1\nmonotonic -1 1 1\nreal -1 1 1\nwoken 1 1 0 0\ndata 5\n"
  check "a futex without a value", lengi(Folder & "/c/futex.c u", 1), "101\nlengi: error: uninit-use: a futex wait reads an uninitialised value\n"
  check "another call of the futex", lengi(Folder & "/c/futex.c o", 1), "103\nlengi: error: unsupported: futex operation 3\n"

proc turns(program: string; options = " --outcomes"): string =
  ## The number of orders, then what the program printed or the error, each once, or who waits in a deadlock.
  discard execShellCmd("bin/lengi --all-orders" & options & " " & Folder & "/c/turns.c " & program & " >" & Out & " 2>&1")
  result = ""
  try:
    for line in splitLines(readFile(Out)):
      if line.contains(" orders of the threads were tried"): result = split(line, ' ')[2] & result
      elif line.contains(": lengi: error: "): result.add ", " & split(line, "lengi: error: ")[1]
      elif line.contains(" waits for "): result.add ", " & line.strip
      elif options.len == 0: discard      # the places in the source
      elif line.len > 0 and not line.startsWith("lengi: "): result.add ", " & line
  except: result.add "no output"

check "orders with a recursive lock", turns("a"), "2, 21, 12"
check "orders with a read-write lock", turns("b"), "2, 1, 0"
check "orders with a sleep", turns("c"), "2, 0, 1"
check "orders with one signal for two threads", turns("e"), "36, 0 1, 0 2, 1 1, 1 2, 2 1, 2 2"
check "orders with a detached thread", turns("g"), "4, 0, 1"
check "orders with a thread that nobody joins", turns("l"),
  "2, unfinished-thread: the main thread ended, but thread 1 still runs"
check "orders with a plain write to an atomic variable", turns("m"), "4, 5, 0, -1"
when defined(linux):
  check "orders with a futex", turns("d"), "6, done"
  check "orders with a pipe", turns("f"), "2, 98"
  check "a deadlock with a futex", turns("k", ""), ", the main thread waits for the end of thread 1, thread 1 waits for a futex"
check "a deadlock with a lock", turns("h", ""), ", the main thread waits for the end of thread 1, thread 1 waits for a mutex"
check "a deadlock with a read-write lock", turns("i", ""),
  ", the main thread waits for the end of thread 1, thread 1 waits for a read-write lock"
check "a deadlock with a loop", turns("j", ""), ", the main thread waits for the end of thread 1, " &
  "thread 1 waits for a value that no other thread will write. It reads the value again and again"
check "rare calls of the C library", lengi(Folder & "/c/calls.c"),
  "0\n" &
  "err\n" &
  "2 0 0\n" &
  "0 0 640\n" &
  "7 text 5\n" &
  "1 0 1\n" &
  "-1 1\n" &
  "1 0\n"
check "destroy of a locked mutex", lengi(Folder & "/c/locks.c d", 1), "101\nlengi: error: bad-call: destroy of a locked mutex\n"
check "unlock of a read-write lock", lengi(Folder & "/c/locks.c u", 1), "101\nlengi: error: bad-call: unlock of a read-write lock that this thread does not hold\n"
check "detach", lengi(Folder & "/c/locks.c t", 1), "101\nlengi: error: bad-call: detach of a thread that was already joined or detached\n"
check "a time that is not set", lengi(Folder & "/c/locks.c n", 1), "101\nlengi: error: uninit-use: the time is not initialised\n"
check "a writer that waits for a reader", lengi(Folder & "/c/locks.c w", 1), "101\nlengi: error: deadlock: both threads wait\n"
check "a condition variable that nobody signals", lengi(Folder & "/c/locks.c c", 1), "101\nlengi: error: deadlock: the only thread waits for a condition variable\n"
check "free of a number", lengi(Folder & "/c/calls.c f", 1), "101\nlengi: error: invalid-free: release of address 4096, which is not a pointer to anything\n"
check "common calls of the C library", lengi(Folder & "/c/common.c"),
  "0\n5 x\n5 x\n5 x\n5 12 -7 31 99\n0 1 1 0\ng\n1 0 7\n0 1 1\n1 3\nhi\nu 1 0 -1\n"
const WrongCalls = [
  ("a", "bad-shift: shift of a 128 bit value by 128"),
  ("b", "div-by-zero: division by zero"),
  ("c", "uninit-use: a va_list before va_start"),
  ("d", "invalid-pointer: a va_list without arguments"),
  ("e", "bad-call: the alignment 3 is no power of two"),
  ("f", "bad-call: fclose of a pointer that is no open FILE")]
for w in WrongCalls: check "a wrong call, " & w[0], lengi(Folder & "/c/wrongcalls.c " & w[0], 1), "101\nlengi: error: " & w[1] & "\n"
const WrongKinds = [
  ("a", "%d in the format reads an integer of 4 bytes, but argument 2 of the call is a double"),
  ("b", "%f in the format reads a double, but argument 3 of the call is an integer of 4 bytes"),
  ("c", "%ld in the format reads an integer of 8 bytes, but argument 2 of the call is an integer of 4 bytes"),
  ("d", "%s in the format reads a pointer, but argument 2 of the call is an integer of 4 bytes"),
  ("e", "%p in the format reads a pointer, but argument 2 of the call is an integer of 4 bytes"),
  ("f", "%f in the format reads a double, but argument 2 of the call is an integer of 8 bytes"),
  ("g", "%.1f in the format reads a double, but argument 2 of the call is a pointer"),
  ("h", "%s in the format reads a pointer, but argument 2 of the call is a double"),
  ("i", "* in the format reads an integer of 4 bytes, but argument 2 of the call is a double"),
  ("j", "%zu in the format reads an integer of 8 bytes, but argument 2 of the call is an integer of 4 bytes"),
  ("k", "%-5.2llx in the format reads an integer of 8 bytes, but argument 2 of the call is an integer of 4 bytes"),
  ("l", "%d in the format reads an integer of 4 bytes, but argument 2 of the call is a struct"),
  ("m", "%d in the format reads an integer of 4 bytes, but argument 3 of the call is a double"),
  ("n", "%d in the format reads an integer of 4 bytes, but argument 4 of the call is a double"),
  ("o", "%ld in the format reads an integer of 8 bytes, but argument 4 of the call is an integer of 4 bytes"),
  ("p", "%f in the format reads a double, but argument 3 of the call is an integer of 4 bytes"),
  ("q", "%d in the format reads an integer of 4 bytes, but argument 2 of the call is a double"),
  ("r", "%d in the format reads an integer of 4 bytes, but argument 3 of the call is a double"),
  ("s", "%s in the format reads a pointer, but argument 6 of the call is an integer of 4 bytes"),
  ("t", "%ld in the format reads an integer of 8 bytes, but argument 5 of the call is an integer of 4 bytes"),
  ("A", "va_arg reads an integer of 4 bytes, but argument 3 of the call is a double"),
  ("B", "va_arg reads a double, but argument 2 of the call is an integer of 4 bytes"),
  ("C", "va_arg reads an integer of 8 bytes, but argument 3 of the call is an integer of 4 bytes"),
  ("D", "va_arg reads a pointer, but argument 2 of the call is an integer of 4 bytes"),
  ("E", "va_arg reads an integer of 8 bytes, but argument 2 of the call is an integer of 4 bytes"),
  ("F", "va_arg reads a double, but argument 2 of the call is a pointer"),
  ("G", "va_arg reads a pointer, but argument 2 of the call is a double"),
  ("L", "va_arg reads a struct, but argument 2 of the call is an integer of 4 bytes"),
  ("M", "va_arg reads an integer of 8 bytes, but argument 2 of the call is a struct"),
  ("N", "va_arg reads a struct, but argument 2 of the call is a pointer"),
  ("O", "va_arg reads an integer of 8 bytes, but argument 3 of the call is an integer of 4 bytes"),
  ("P", "va_arg reads an integer of 8 bytes, but argument 3 of the call is an integer of 4 bytes"),
  ("Q", "va_arg reads an integer of 8 bytes, but argument 3 of the call is an integer of 4 bytes"),
  ("R", "va_arg reads a pointer, but argument 4 of the call is an integer of 4 bytes"),
  ("S", "va_arg reads an integer of 8 bytes, but argument 35 of the call is an integer of 4 bytes"),
  ("T", "va_arg reads a pointer, but argument 3 of the call is an integer of 4 bytes"),
  ("H", "va_arg reads an integer of less than 4 bytes, but C passes it as an int"),
  ("I", "va_arg reads an integer of less than 4 bytes, but C passes it as an int"),
  ("J", "va_arg reads an integer of less than 4 bytes, but C passes it as an int"),
  ("K", "va_arg reads a float of 4 bytes, but C passes it as a double")]
for w in WrongKinds:
  check "a variable argument of another kind, " & w[0], lengi(Folder & "/c/varargs.c " & w[0], 1),
    "101\nlengi: error: bad-call: " & w[1] & "\n"
check "variable arguments of the right kinds", lengi("--leaks " & Folder & "/c/varargs.c"),
  "0\n" &
  "x 120 -2 3 1 1.5 1 0\n" &
  "1099511627776 1099511627776 1 8 1099511627776 ffffffff 7\n" &
  "5 6 A 2\n" &
  "1 0 5\n" &
  "   7|2.00  |te\n" &
  "text 1.2e+01 3 0x1p+0\n" &
  "more than the format needs\n" &
  "8 0\n" &
  "20 1\n" &
  "8 9\n" &
  "2 5\n" &
  "5005 6\n" &
  "2 3 0\n" &
  "3 0.5\n" &
  "1 two 3.0 4 5\n" &
  "3.0 four\n" &
  "1|2|three\n" &
  "1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34.0 35\n" &
  "630\n"
when defined(linux):
  check "functions of Linux", lengi(Folder & "/c/linux.c"), "0\n0 100 32 1 1\n0 1 x 1 0\n0 0 0 0 0 0 0 1\n/\n/usr\n4\n"
  const Limits = [
    ("a", "fork with memory that is mapped with MAP_SHARED"),
    ("b", "fork with a timerfd"),
    ("c", "system with memory that is mapped with MAP_SHARED"),
    ("d", "system with a timerfd"),
    ("e", "execv with memory that is mapped with MAP_SHARED"),
    ("f", "posix_spawn with memory that is mapped with MAP_SHARED"),
    ("g", "posix_spawn with a timerfd"),
    ("h", "a signal handler with SA_SIGINFO"),
    ("i", "sigaction with the flags 2"),
    ("j", "ioctl with the request 21537"),
    ("k", "glob with the flags 8"),
    ("l", "glob with a function for errors"),
    ("m", "freopen without a path"),
    ("n", "pthread_exit in the main thread"),
    ("o", "wait4 with a place for the used resources"),
    ("p", "gettimeofday with a time zone"),
    ("q", "sendmsg with extra data"),
    ("r", "a format string with a width or precision above 1000000"),
    ("s", "a format string with %ls or %lc and a character above 127"),
    ("t", "dlopen of the program itself"),
    ("u", "setrlimit of the resource 3"),
    ("v", "fcntl with command 6"),
    ("w", "posix_spawnattr_setflags with the flags 16"),
    ("x", "a format string with %n"),
    ("y", "dlsym for the C function a64l"),
    ("z", "a call of dlopen for libresolv.so.2")]
  for m in Limits:
    check "a limit, " & m[0], lengi(Folder & "/c/limits.c " & m[0], 1), "103\nlengi: error: unsupported: " & m[1] & "\n"
  const Unset = [
    ("a", "uninit-use: an intrinsic uses an uninitialised value"),
    ("b", "uninit-use: strtok_r reads an uninitialised pointer"),
    ("c", "uninit-use: an entry of environ has no value"),
    ("d", "uninit-use: globfree reads a glob_t without a value"),
    ("e", "uninit-use: freeaddrinfo reads an uninitialised pointer"),
    ("f", "bad-call: dlclose of a pointer that is not from dlopen"),
    ("g", "uninit-use: iconv uses an uninitialised value"),
    ("h", "uninit-use: a function of exec reads an uninitialised pointer"),
    ("i", "uninit-use: sigaction reads an uninitialised value"),
    ("j", "uninit-use: epoll_ctl reads uninitialised events"),
    ("k", "uninit-use: a C function reads an uninitialised value"),
    ("l", "uninit-use: poll reads uninitialised events"),
    ("m", "uninit-use: sendmsg reads an uninitialised pointer"),
    ("n", "uninit-use: sendmsg reads an uninitialised pointer"),
    ("o", "uninit-use: a C function reads an uninitialised iovec"),
    ("p", "uninit-use: posix_spawnattr_destroy gets an object that is not initialised"),
    ("q", "uninit-use: posix_spawnattr_setsigmask reads an uninitialised set of signals"),
    ("r", "uninit-use: a futex call without a bit set"),
    ("s", "uninit-use: the time limit of a futex wait"),
    ("t", "bad-call: join of a thread that fork has not copied")]
  for m in Unset: check "without a value, " & m[0], lengi(Folder & "/c/unset.c " & m[0], 1), "101\nlengi: error: " & m[1] & "\n"
check "main is a variable", lengi(Folder & "/c/nomain.c"), "2\nlengi: no function main in the C files\n"
when not defined(macosx):
  check "iconv and dlsym", lengi(Folder & "/c/iconv.c"), "0\n1 1 4 0 3\n0 0 8: 61 00 e9 00 ac 20 21 00\n0 1\n7 1 0\n"
check "a struct that only one of two files knows", lengi("--c-file:" & Folder & "/c/unit_a.c " & Folder & "/c/unit_b.c"),
  "0\n4 8 4\n"
check "functions before and after main", lengi(Folder & "/c/around.c"), "3\n" &
  "both 10\n" &
  "first 11 1\n" &
  "second 12 5\n" &
  "main 13 0\n" &
  "1 -1\n" &
  "registered 14\n" &
  "early 15\n" &
  "late 16\n" &
  "both 17\n"
# --- repeats, callbacks, the end of a program, one mistake for each letter
check "jumps, signals and the end", lengi(Folder & "/c/repeats.c"), "3\n" &
  "0x1p-54 0x1p-26\n-0x1p+1 0x1p+1\n100 12 7 21\n3141\n3141 1\n-3 -1 3 4\nthrough a pointer\nfirst\nlast\ntail\n"
const Callbacks = [
  ("a", "0\n5\n"), ("b", "9\n"), ("c", "0\n012345\n"), ("d", "0\n012345\n"), ("e", "0\nworker\njoined\n012345\n"),
  ("f", "0\n524130\nworker\njoined\n"), ("g", "0\n524130\nchild\n4\n"), ("h", "0\n524130\nagain\nagain\nagain\n"),
  ("i", "6\n524130\nleaves\nafter\n"), ("j", "0\n524130\njumped\nsignal\nslept\n"), ("l", "0\n524130\nworker\n"),
  ("m", "0\n1\n524130\n")]
for c in Callbacks: check "callbacks, " & c[0], lengi(Folder & "/c/callbacks.c " & c[0]), c[1]
check "callbacks before main", lengi("--c-option:-DEARLY " & Folder & "/c/callbacks.c z"),
  "0\nchild\nworker\nslept\nsignal\n4\njumped\n524130\n"
const Ends = [
  ("a", "6\ntwo\none\nafter\nover\n"), ("b", "6\ntwo\none\nafter\nover\n"), ("c", "8\nnow\n"),
  ("e", "3\nafter\nover\n"), ("f", "5\nxyz\nafter\nover\n"), ("g", "5\n0x\ny\nafter\nover\n"),
  ("h", "5\n0 1\nafter\nover\n"), ("i", "5\ntext\nafter\nover\n")]
for e in Ends: check "the end of a program, " & e[0], lengi(Folder & "/c/ends.c " & e[0]), e[1]
check "atexit with a C function", lengi(Folder & "/c/ends.c d", 1),
  "103\nlengi: error: unsupported: atexit with the C function abort\n"
const Mistakes = [
  ("a", "uninit-use: a case selector uses an uninitialised value"),
  ("b", "uninit-use: call through an uninitialised proc pointer"),
  ("c", "uninit-use: argument 1 of the C function free"),
  ("d", "uninit-use: argument 3 of the C function memset"),
  ("e", "uninit-use: arithmetic uses an uninitialised value"),
  ("f", "uninit-use: longjmp uses a buffer that setjmp did not fill"),
  ("g", "out-of-bounds: an array of variable length with -4 bytes"),
  ("h", "uninit-use: argument 2 of the C function printf"),
  ("i", "deadlock: all 4 threads wait"),
  ("j", "data-race: write of 1 byte of global shared of 8 bytes races with the write by the main thread"),
  ("k", "data-race: write of 1 byte of global shared of 8 bytes races with the read by the main thread"),
  ("l", "unfinished-thread: the main thread ended, but thread 1 has not started yet"),
  ("m", "unfinished-thread: the main thread ended, but thread 1 still waits for the end of its sleep, and 1 more"),
  ("n", "use-after-free: 4-byte read of released heap block of 4 bytes"),
  ("o", "bad-call: other: a proc with 2 parameters is called with 0"),
  ("p", "bad-call: the pointer does not point to a proc"),
  ("q", "bad-call: the pointer does not point to a proc"),
  ("r", "bad-call: other: a proc with 2 parameters is called with 1"),
  ("s", "uninit-use: the exit code of the program"),
  ("v", "bad-call: call of a nil proc"),
  ("w", "bad-conversion: conversion of 1e+30 to a signed integer of 32 bits, which cannot hold it"),
  ("x", "uninit-use: a conversion uses an uninitialised value"),
  ("y", "uninit-use: arithmetic uses an uninitialised value"),
  ("z", "out-of-bounds: 1-byte read at offset 4 of heap block of 4 bytes")]
for m in Mistakes: check "a mistake in C, " & m[0], lengi(Folder & "/c/mistakes.c " & m[0], 1), "101\nlengi: error: " & m[1] & "\n"
when defined(linux):
  check "syscall with a wrong size", lengi(Folder & "/c/mistakes.c t", 1),
    "101\nlengi: error: out-of-bounds: 1-byte write at offset 8 of heap block of 8 bytes\n"
  check "syscall without a number", lengi(Folder & "/c/mistakes.c u", 1),
    "101\nlengi: error: uninit-use: argument 1 of the C function syscall\n"
check "a signal ends the program", lengi(Folder & "/c/mistakes.c A", 1), "143\nlengi: stopped by SIGTERM\n"
check "a signal ends the program in a thread", lengi(Folder & "/c/mistakes.c B", 2),
  "143\nlengi: stopped by SIGTERM\n  the main thread waits for the end of its sleep\n"
check "a line that is too long", lengi(Folder & "/c/longline.c", 4),
  "101\nlengi: error: out-of-bounds: 4-byte write at offset 24 of heap block of 4 bytes\n  at " & Folder &
  "/c/longline.c(5, 343) in main\n    5 | ... " & repeat("ž€😀 ", 7) & "\"; p[strlen(s) / 50] = 1; const char *t = \"" &
  repeat("čárka ", 4) & "čá...\n      | " & repeat(' ', 36) & "^\n"
const WrongOptions = [
  ("--costs --track:1", "--costs and --track cannot be used together"),
  ("--hooks --costs", "--hooks cannot be used with --costs, --track, --inputs, --all-orders, --order or fuzz"),
  ("--coverage --fail-allocs",
   "--coverage cannot be used with --inputs, --fail-allocs, --fail-calls, --hooks, --all-orders, --order or fuzz"),
  ("--time:3", "--time and --runs are for fuzz, --fail-allocs, --fail-calls and --weak-contracts"),
  ("--all-orders --many-seeds:2", "--all-orders and --order cannot be combined with --many-seeds or --max-heap"),
  ("--outcomes", "--outcomes and --max-switches need --all-orders"),
  ("--growth --all-orders", "--growth is for one run, it cannot be used with test, fuzz, --inputs, --all-orders, --order, " &
    "--hooks, --laws, --contracts, --exclusive, --fail-allocs or --fail-calls"),
  ("--track:-1", "cannot use the option --track:-1, see lengi --help"),
  ("--fail-calls-from:0", "cannot use the option --fail-calls-from:0, see lengi --help"),
  ("--time:10000000000", "cannot use the option --time:10000000000, see lengi --help"),
  ("--max-heap:10000000000000", "cannot use the option --max-heap:10000000000000, see lengi --help"),
  ("--nim:", "cannot use the option --nim:, see lengi --help")]
for w in WrongOptions: check "options " & w[0], lengi(w[0] & " " & Folder & "/c/add.c"), "2\nlengi: " & w[1] & "\n"
check "allocations and calls fail", lengi("--fail-allocs --fail-calls " & Folder & "/c/fails.c", 1),
  "0\nlengi: 1 allocation at 1 place and 3 calls at 3 places, 8 runs with a failure: 8 ok, 0 failed, 0 unsupported\n"
check "all calls fail from one on", lengi("--fail-calls-from:2 " & Folder & "/c/fails.c"),
  "3\nlengi: call 2 and the 1 after it failed, read with errno 5, the first at " & Folder & "/c/fails.c(6, 11)\n"
check "a run that ends with a signal", lengi("--fail-allocs " & Folder & "/c/fails.c x", 1),
  "101\nlengi: the run ended with exit code 134\n"
check "a run that ends with 255", lengi("--fail-allocs " & Folder & "/c/fails.c x y"),
  "0\nlengi: 1 allocation at 1 place, 2 runs with a failure: 2 ok, 0 failed, 0 unsupported\n"
check "an error before any failure", lengi("--fail-allocs " & Folder & "/c/bounds.c", 1),
  "101\nlengi: error: out-of-bounds: 4-byte write at offset 16 of heap block of 16 bytes\n"
proc leng(name, body: string; lines = 1): string =
  ## Runs a program in Leng with these statements in `main`.
  let folder = "nimcache/refused/" & name
  try:
    createDir path(folder)
    writeFile folder & "/part.c.nif", """
(.nif27)
(stmts@,1,part.nim
 (type :Pair.0. . (object . (fld :a.0 . (i 8)) (fld :b.0 . (i 32))))
 (proc@,1 :zero.0. (params (param :d.0 . (ptr Pair.0.)) (param :n.0 . (u 64))) (void) (pragmas (intrinsic "zeroMemIns")) .)
 (proc@,1 :copy.0. (params (param :d.0 . (ptr Pair.0.)) (param :s.0 . (ptr Pair.0.)) (param :n.0 . (u 64))) (void)
  (pragmas (intrinsic "copyMemIns")) .)
 (proc@,1 :compare.0. (params (param :d.0 . (ptr Pair.0.)) (param :s.0 . (ptr Pair.0.)) (param :n.0 . (u 64))) (i 32)
  (pragmas (intrinsic "cmpMemIns")) .)
 (proc@,1 :one.0. (params (param :x.0 . (i 32))) (i 32) . (stmts (ret x.0)))
 (proc@,1 :main.0. (params) (i 32) (pragmas (exportc "main")) (stmts
  (var :n.0 . (i 32) 1)
  (var :x.0 . Pair.0. .)
  (var :y.0 . Pair.0. .)
  (var :p.0 . (ptr (i 32)) (addr n.0))
""" & body & """
  (ret 0))))
"""
  except: return "cannot write " & folder
  result = lengi(folder, lines)
# Leng that the compiler never makes. lengi has to refuse it and not to guess.
const Refused = [
  ("case", "(case n.0 (of (ranges n.0) (stmts)))", "case value"),
  ("pointers", "(asgn p.0 (add (ptr (i 32)) p.0 p.0))", "sum of two pointers"),
  ("aggregates", "(if (elif (eq x.0 y.0) (stmts)))", "comparison of aggregates"),
  ("value", "(call n.0)", "call through a value that is no proc pointer"),
  ("arguments", "(call one.0.)", "call with a wrong number of arguments"),
  ("offset", "(asgn n.0 (offsetof Pair.0. c.0))", "offsetof"),
  ("size", "(asgn n.0 (sizeof (array Lost.0. 3)))", "size of an unknown type"),
  ("raise", "(raise .)", "C++ exceptions")]
for r in Refused: check "Leng, " & r[0], leng(r[0], r[1]), "103\nlengi: error: unsupported: " & r[2] & "\n"
check "memory instructions", leng("memory", """
  (instr zero.0. (addr x.0) 8u)
  (asgn (dot x.0 b.0) 5)
  (var :size.0 . (u 64) 8u)
  (instr copy.0. (addr y.0) (addr x.0) size.0)
  (asgn n.0 (instr compare.0. (addr x.0) (addr y.0) 8u))
  (if (elif (neq n.0 0) (stmts (ret 1))))
  (asgn (dot y.0 b.0) 6)
  (asgn n.0 (instr compare.0. (addr x.0) (addr y.0) 8u))
  (if (elif (le 0 n.0) (stmts (ret 2))))
  (instr zero.0. (addr y.0) size.0)
  (if (elif (neq (dot y.0 b.0) 0) (stmts (ret 3))))
  (ret (dot x.0 b.0))"""), "5\n"
# ---
check "integers of 128 bits in a packed struct", lengi(Folder & "/c/packedwide.c"), "0\n8 -6 4\n"
check "a pointer to 128 bits that is not aligned", lengi(Folder & "/c/packedwide.c x", 2),
  "101\n8 -6 4\nlengi: error: misaligned: 16-byte read at offset 4 of heap block of 64 bytes needs alignment 16\n"
check "integers of 128 bits", lengi(Folder & "/c/wide.c"), "0\n" &
  "e6b0cc0bd3523abe\n" &
  "0 ffffffffffffffff\n" &
  "field 000000bfffffffffffffffffffffffff\n" &
  "post 000000bfffffffffffffffffffffffff\n" &
  "pre 000000c0000000000000000000000001\n" &
  "minus fffffffffffffffffffffffffffffffe\n" &
  "mixed ffffffffffffffffffffffffffffffff\n" &
  "twice fffffffffffffffffffffffffffffffc\n" &
  "real fffffff360d3632fb98b000000000000\n" &
  "choice fffffffffffffffffffffffffffffffe\n" &
  "0 0 1 4 16 32\n" &
  "many 00000000000000000000000000000007\n" &
  "2\n" &
  "global ffffffffffffffffffffffffffffe4a8\n" &
  "second 00000000000000000000000000000001\n" &
  "named 00000000000000000000000000000012\n"
when defined(linux):     # headers and functions that other systems do not have
  check "errno", lengi(Folder & "/c/errno.c"),
    "0\nexp ERANGE\nlog ERANGE\nsqrt EDOM\nsqrtf EDOM\npow ERANGE\nldexp ERANGE\nldexp ERANGE\nldexp -\n" &
    "malloc ENOMEM\ncalloc ENOMEM\nrealloc ENOMEM\nmmap ENOMEM\nkept ERANGE\n"
  check "a transparent union", lengi(Folder & "/c/address.c"), "0\n0 0 127.0.0.1 1 16 -1\n"
  check "a file and a library", lengi(Folder & "/c/files.c " & Folder & "/c/files.c", 2),
    "103\n1 1 5 -1 /dev/tty 1\nlengi: error: unsupported: a call of dlopen for libresolv.so.2\n"
  check "vectors and the functions of emmintrin.h", lengi(Folder & "/c/vectors.c"), "0\n" &
    "integers c28e5510216cd0de\n" &
    "reals a208ddabc29a538a\n" &
    "5 -7 18 -15, -1 0, -4 -2, 0 127\n"
  check "features of the processor", lengi(Folder & "/c/cpuid.c"), "0\n0 0 0 0 0\n"
  check "a barrier for threads", lengi("--many-seeds:20 " & Folder & "/c/barrier.c"),
    "0\nlengi: 20 seeds without an error\n3 0 1\n"
check "a missing file", lengi(Folder & "/c/none.c"), "2\nlengi: no file " & Folder & "/c/none.c\n"
check "hooks in C", lengi("--hooks " & Folder & "/c/bounds.c"),
  "2\nlengi: --hooks, --laws, --contracts and --exclusive are for programs in Nimony\n"
check "memory orders in C", lengi("--many-seeds:20 --c-option:-DORDERED " & Folder & "/c/publish.c"),
  "0\nlengi: 20 seeds without an error\n42\n2\n"
check "memory orders in C that are too weak", lengi(Folder & "/c/publish.c", 2),
  "101\nlengi: error: data-race: read of 4 bytes of global data of 4 bytes races with the write by thread 1\n" &
  "  at " & Folder & "/c/publish.c(28, 10) in main\n"
check "a lost update in C", lengi("--lost-updates " & Folder & "/c/lost.c", 2),
  "101\nlengi: error: lost-update: " & $sizeof(clong) & "-byte write of global total of " & $sizeof(clong) &
  " bytes loses the write by thread 1, the value comes from an older one\n  at " & Folder & "/c/lost.c(13, 11) in add\n"
check "a lost update after many writes", lengi("--lost-updates " & Folder & "/c/lostlater.c", 2),
  "101\nlengi: error: lost-update: 4-byte write of global total of 4 bytes loses the write by thread 1, " &
  "the value comes from an older one\n  at " & Folder & "/c/lostlater.c(36, 9) in main\n"

if getEnv("NIM", "").len > 0:
  check "an error in Nim 2", lengi("nim " & Folder & "/nim2/bounds.nim", 6),
    "101\nlengi: error: out-of-bounds: 8-byte write at offset 32 of heap block of 32 bytes\n" &
    "  at " & Folder & "/nim2/bounds.nim(5) in fill\n    5 |     b.data[i] = i\n" &
    "  called from " & Folder & "/nim2/bounds.nim(8) in main\n" &
    "  called from " & Folder & "/nim2/bounds.nim(10) in the top level of bounds.nim\n" &
    "  allocated at " & Folder & "/nim2/bounds.nim(7)\n"
  const Tests = "nimcache/tcprogram-tests"
  discard execShellCmd("rm -rf " & Tests & " && mkdir -p " & Tests & " && echo 'echo 1' > " & Tests & "/tone.nim")
  check "a folder with tests in Nim 2", lengi("nim test --budget:accept " & Tests),
    "0\n" & Tests & "/tone.nim: ok, stored\n1 program: 1 ok, 0 failed, 0 unsupported\n"
  check "the compiler in the stored costs",
    $(execShellCmd("grep -q '^compiler: Nim Compiler' " & Tests & "/costs.txt") == 0), "true"
  check "a race in the library of Nim 2", lengi("nim " & Folder & "/nim2/pool.nim", 3).split("(")[0],
    "101\nlengi: error: data-race: write of 8 bytes of global readyWorker of 8 bytes races with the write by thread 1\n" &
    "  at pure/concurrency/threadpool.nim"
  check "a short name in Nim 2", lengi("nim " & Folder & "/nim2/m.nim"), "0\nthe folder of its C files ends with this name\n"
  check "a global in Nim 2", lengi("nim " & Folder & "/nim2/global.nim"),
    "101\nlengi: error: out-of-bounds: 4-byte write at offset 12 of global plain of 12 bytes\n" &
    "  at " & Folder & "/nim2/global.nim(4) in fill\n    4 |   for i in 0 ..< n: p[i] = int32(i)\n" &
    "  called from " & Folder & "/nim2/global.nim(6) in the top level of global.nim\n" &
    "  help: check the index and the size that was allocated. Raw pointers and slices of them have no bounds checks.\n"
  check "tables and hashes", lengi("nim --leaks --mm:orc -d:release " & Folder & "/nim2/tables.nim"),
    "0\n5 4328536765788902069 -8347672646840470193 -3187588326247851814 3\n"
  check "programs that osproc starts", lengi("nim --leaks --mm:orc " & Folder & "/nim2/processes.nim"),
    "0\n(output: \"out\\nerr\\n\", exitCode: 3)\nthrough a pipe\n0\nvalue\n/\n"
  check "closures without captures", lengi("nim --leaks --mm:orc " & Folder & "/nim2/closures.nim"), "0\n8\n12\n6\n"
  check "lines of Nim 2 that did not run", lengi("nim --coverage " & Folder & "/nim2/lines.nim"),
    "0\nFEW\nlengi: 7 of 8 lines ran, these did not:\n  " & Folder & "/nim2/lines.nim(10)  echo \"nine\"\n"
  check "a data race in Nim 2", lengi("nim " & Folder & "/nim2/race.nim", 1),
    "101\nlengi: error: data-race: read of 8 bytes of global total of 8 bytes races with the write by thread 1\n"
  for seed in 0 .. 2:
    check "the collector of refc", lengi("nim --mm:refc --warnings:off --seed:" & $seed & " " & Folder & "/nim2/collector.nim"),
      "0\n" & "aaa-bbb-ccc-ddd-eee56\ntrue\n2754\n4/1 5/2\ninvalid integer: zz\ntrue\n"
  when not defined(macosx):
    check "std/encodings", lengi("nim --leaks --mm:orc " & Folder & "/nim2/encodings.nim"), "0\n16 příliš žluťoučký\n4\ncaught\n"
  for way in ["goto", "setjmp"]:
    check "pages of refc", lengi("nim --mm:refc --exceptions:" & way & " " & Folder & "/nim2/pages.nim"), "0\ncaught\n26 689\n"
  check "an option that nobody knows", lengi("nim --leakz " & Folder & "/nim2/race.nim", 0), "2\n"
else:
  echo "tcprogram: NIM is not set, no tests of Nim 2"
  if getEnv("LENGI_ALL_TESTS", "").len > 0: inc errors
echo "tcprogram: ", errors, " errors"
if errors > 0: quit 1
