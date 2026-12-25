## `FILE` of the C library. The program gets the address of a heap block of its own, so that lengi reports the use of a
## file after `fclose` and a file that is never closed. The buffer and the position are in the C library of the host.

import std / tables
import platform, values, memory, code, cnames, transfer, printf, externs, folders, macos, cstrings, times, hostinfo

const
  Eof = -1

proc hostFopen(path, mode: pointer): unchecked pointer {.importc: "fopen", header: "<stdio.h>".}
proc hostFflush(f: nil pointer): int32 {.importc: "fflush", header: "<stdio.h>".}
proc hostFclose(f: pointer): int32 {.importc: "fclose", header: "<stdio.h>".}
proc hostFputc(c: int32; f: pointer): int32 {.importc: "fputc", header: "<stdio.h>".}
proc hostFgetc(f: pointer): int32 {.importc: "fgetc", header: "<stdio.h>".}
proc hostFread(buf: pointer; size, n: uint; f: pointer): uint {.importc: "fread", header: "<stdio.h>".}
proc hostFwrite(buf: pointer; size, n: uint; f: pointer): uint {.importc: "fwrite", header: "<stdio.h>".}
proc hostFseek(f: pointer; offset: int; origin: int32): int32 {.importc: "fseek", header: "<stdio.h>".}
proc hostFtell(f: pointer): int {.importc: "ftell", header: "<stdio.h>".}
proc hostRewind(f: pointer) {.importc: "rewind", header: "<stdio.h>".}
proc hostFeof(f: pointer): int32 {.importc: "feof", header: "<stdio.h>".}
proc hostFerror(f: pointer): int32 {.importc: "ferror", header: "<stdio.h>".}
proc hostFileno(f: pointer): int32 {.importc: "fileno", header: "<stdio.h>".}

proc flushFiles*() =
  ## At the end of the program, for files that it did not close. `quit` of lengi itself does not do it.
  discard hostFflush(nil)

proc openFile(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  var path: Buffer = @[]
  var mode: Buffer = @[]
  result = fetchCString(m, toPointer(a[0]), path)
  if not result.failed: result = fetchCString(m, toPointer(a[1]), mode)
  if result.failed: return
  let f = hostFopen(data(path), data(mode))
  keepErrno m, h
  if f == nil: return
  result = heapAlloc(m, FileSize, false, h.site, dest)
  h.files[int32(dest.prov)] = f

proc fileArg(f: CFn): int =
  ## Where the function takes its `FILE`.
  case f
  of FnFputs, FnFputc: 1
  of FnFgets: 2
  of FnFread, FnFwrite: 3
  else: 0

proc closeFile(m: Machine; h: var Host; p: Pointer; file: pointer; dest: var Scalar): Failure =
  h.files.del int32(p.prov)
  dest = number(int(hostFclose(file)))
  result = heapFree(m, p, h.site)

proc writeText(s: Buffer; file: pointer): Scalar =
  if s.len == 0: return number(0)
  let n = uint(s.len)
  result = number(if hostFwrite(cast[pointer](addr s[0]), 1'u, n, file) == n: s.len else: Eof)

proc readLine(m: Machine; a: Regs; file: pointer; dest: var Scalar): Failure =
  ## As `fgets`: at most one line, with its end and a zero.
  let room = int(int32Of(a[1]))
  var s: Buffer = @[]
  while s.len < room - 1 and (s.len == 0 or s[s.len - 1] != uint8('\n')):
    let c = hostFgetc(file)
    if c < 0'i32: break
    s.add uint8(c)
  result = ok()
  if s.len == 0: return
  s.add 0'u8
  dest = a[0]
  result = put(m, toPointer(a[0]), s, s.len)

proc moveBlocks(m: Machine; f: CFn; a: Regs; file: pointer; dest: var Scalar): Failure =
  ## `fread` and `fwrite` with `a[2]` blocks of `a[1]` bytes.
  let size = uint(a[1].bits)
  let total = cast[int](a[1].bits * a[2].bits)
  var s: Buffer = @[]
  result = ok()
  if total <= 0: return
  if f == FnFwrite:
    result = fetch(m, toPointer(a[0]), total, s)
    if not result.failed: dest = number(int(hostFwrite(data(s), size, uint(a[2].bits), file)))
  else:
    let room = roomAt(m, toPointer(a[0]), total)
    s = buffer(room)
    let got = int(hostFread(data(s), 1'u, uint(room), file))
    dest = number(got div int(size))
    result = put(m, toPointer(a[0]), s, got)

proc callStdio(m: Machine; h: var Host; f: CFn; a: Regs; n: int; dest: var Scalar): Failure =
  if f == FnFopen: return openFile(m, h, a, dest)
  if f == FnFflush and a[0].bits == 0'u64:   # all files, and what `printf` wrote
    discard hostFflush(nil)
    return callExtern(m, h, f, a, n, dest)
  let p = settled(m.mem, toPointer(a[fileArg(f)]))
  var file: nil pointer = nil
  result = openHandle(m, h, f, p, FileSize, "FILE", file)
  if result.failed or file == nil: return
  case f
  of FnFclose: result = closeFile(m, h, p, file, dest)
  of FnFflush: dest = number(int(hostFflush(file)))
  of FnFputs, FnFprintf:
    var s: Buffer = @[]
    result = if f == FnFputs: fetchText(m, toPointer(a[0]), high(int), s) else: format(m, toPointer(a[1]), a, 2, n, s)
    if not result.failed: dest = writeText(s, file)
  of FnFputc: dest = number(int(hostFputc(int32Of(a[0]), file)))
  of FnFgets: result = readLine(m, a, file, dest)
  of FnFgetc: dest = number(int(hostFgetc(file)))
  of FnFread, FnFwrite: result = moveBlocks(m, f, a, file, dest)
  of FnFseek: dest = number(int(hostFseek(file, cast[int](a[1].bits), int32Of(a[2]))))
  of FnFtell: dest = number(hostFtell(file))
  of FnRewind: hostRewind file
  of FnFeof: dest = number(int(hostFeof(file)))
  of FnFerror: dest = number(int(hostFerror(file)))
  of FnFileno: dest = number(int(hostFileno(file)))
  else: result = misplaced(f)
  keepErrno m, h

proc callC*(m: Machine; h: var Host; id: int32; a: Regs; n: int; dest: var Scalar): Failure =
  ## Any C function that does not wait. `dest` gets the result as C returns it, the caller extends it to its type.
  let f = CFn(id)
  clearErrno()
  dest = number(0)
  result = checkArgs(f, a, n)
  if result.failed: return
  if isStdioCall(id): result = callStdio(m, h, f, a, n, dest)
  elif isFolderCall(id): result = folderCall(m, h, f, a, dest)
  elif isMacCall(id): result = macCall(m, h, f, a, dest)
  elif isStringCall(id): result = stringCall(m, h, f, a, dest)
  elif isTimeCall(id): result = timeCall(m, h, f, a, dest)
  elif isInfoCall(id): result = infoCall(m, h, f, a, dest)
  else: result = callExtern(m, h, f, a, n, dest)
