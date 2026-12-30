## Where lengi writes its reports and messages: to the stderr that it was started with. The program may send descriptor
## 2 somewhere else, as a child process does whose output is captured, and nobody would see the report. So a run keeps
## a duplicate under a high number. For the program that number is a closed descriptor, except in `/proc/self/fd`.
## The same holds for the file that tells another process of lengi what a run has found.

import std / strutils
import platform, hostfiles

const
  GetFlags = 1'i32       ## the command of `fcntl` that only works for an open descriptor
  SetFlags = 2'i32
  Interrupted = 4'i32    ## EINTR

{.feature: "assumeSync".}      # lengi has one thread

var messageFile = 2'i32
var resultFile = -1'i32
var linesFile = -1'i32

proc hostFcntl(fd, command, least: int32): int32 {.importc: "fcntl", header: "<fcntl.h>".}
proc hostPwrite(fd: int32; data: pointer; n, at: int): int {.importc: "pwrite", header: "<unistd.h>".}
proc hostPoll(files: pointer; n: uint; timeout: int32): int32 {.importc: "poll", header: "<poll.h>".}
proc hostFstat(fd: int32; buf: pointer): int32 {.importc: "fstat", header: "<sys/stat.h>".}
proc hostIsatty(fd: int32): int32 {.importc: "isatty", header: "<unistd.h>".}

proc duplicate(fd: int32): int32 =
  ## Under a high number. -1 if there is none, for example because few open files are allowed.
  result = -1'i32
  for least in [1000'i32, 200'i32, 20'i32]:
    result = hostFcntl(fd, DupFdCloexec, least)
    if result >= 0'i32: return

proc highFile*(fd: int32): int32 =
  ## Moves the file to a high number, where the program does not meet it. -1 if that fails.
  result = if fd >= 0'i32: duplicate(fd) else: -1'i32
  if fd >= 0'i32: discard hostClose(fd)

proc keepMessages(fd: int32) =
  let copy = duplicate(fd)
  messageFile = if copy >= 0'i32: copy else: 2'i32

proc keepStderr*() =
  ## At the start of a run.
  keepMessages 2'i32

proc keepResult*(fd: int32) =
  ## The run will write what it finds to this file. The number `fd` is free afterwards.
  let copy = duplicate(fd)
  if resultFile > 2'i32: discard hostClose(resultFile)      # that of the process which has started this one
  resultFile = if copy >= 0'i32: copy else: fd
  if copy >= 0'i32: discard hostClose(fd)

proc passResult*(): int32 =
  ## The number of that file for the program that is about to replace this process, -1 if there is none.
  if resultFile >= 0'i32: discard hostFcntl(resultFile, SetFlags, 0'i32)
  result = resultFile

proc writeResult*(finding: uint8): bool =
  var value = finding
  result = resultFile < 0'i32 or hostPwrite(resultFile, addr value, 1, 0) == 1

proc hasResultFile*(): bool = resultFile >= 0'i32

proc writeCosts*(text: string): bool =
  ## What the run cost goes behind the kind of the error, see budget.nim.
  var text = text
  result = hostPwrite(resultFile, cast[pointer](text.toCString), text.len, 1) == text.len

proc keepLines*(fd: int32) =
  ## The file for the lines that ran, see coverage.nim. All processes share its end, so nobody writes over another one.
  let copy = duplicate(fd)
  linesFile = if copy >= 0'i32: copy else: fd
  if copy >= 0'i32: discard hostClose(fd)

proc passLines*(): int32 =
  ## As `passResult`.
  if linesFile >= 0'i32: discard hostFcntl(linesFile, SetFlags, 0'i32)
  result = linesFile

proc addLines*(text: string): bool =
  var text = text
  result = text.len == 0 or linesFile >= 0'i32 and
    hostWrite(linesFile, cast[pointer](text.toCString), text.len) == text.len

proc keptLines*(): string = contents(linesFile)

proc renewStderr*() =
  ## Descriptor 2 is another file now, and lengi has changed it, not the program.
  if messageFile > 2'i32: discard hostClose(messageFile)
  keepMessages 2'i32

proc visible*(fd: int32): int32 {.inline.} =
  ## The descriptor for a call of the program, -1 instead of one that belongs to lengi.
  if fd > 2'i32 and (fd == messageFile or fd == resultFile or fd == linesFile): -1'i32 else: fd

proc makeRoom*(fd: int32) =
  ## The program is about to use this number for a descriptor of its own, by `dup2`.
  if visible(fd) == fd: return
  if fd == messageFile: keepMessages fd
  elif fd == resultFile: resultFile = duplicate(fd)
  else: linesFile = duplicate(fd)

var startFolder = ""
var halfLines: array[2, bool]      ## of stdout and stderr, after the last write of the program

proc keepFolder*(folder: string) =
  ## Before the program changes it. The files in reports are relative to the first one.
  if startFolder.len == 0: startFolder = folder

proc fromStart*(file: string): string =
  if startFolder.len > 0 and file.len > 0 and file[0] != '/': startFolder & "/" & file else: file

proc noteOutput*(fd: int32; last: uint8) =
  if fd == 1'i32 or fd == 2'i32: halfLines[int(fd) - 1] = last != uint8('\n')

proc isSameFile(a, b: int32): bool =
  const Size = 144
  var x = default(array[Size, uint8])
  var y = default(array[Size, uint8])
  if hostFstat(a, addr x[0]) != 0'i32 or hostFstat(b, addr y[0]) != 0'i32: return false
  result = true
  for i in 0 ..< 16:                   # device and inode
    if x[i] != y[i]: return false

proc afterHalfLine*(): bool =
  ## The program has written no newline at the end to the file that gets the messages.
  result = false
  for i in 0 ..< halfLines.len:
    if halfLines[i] and isSameFile(int32(i + 1), messageFile): return true

proc messagesOnTerminal*(): bool = hostIsatty(messageFile) != 0'i32

proc plain*(s: string): string =
  ## Without the escape codes of the terminal.
  if s.find('\e') < 0: return s
  result = ""
  var i = 0
  while i < s.len:
    if s[i] == '\e':
      inc i
      if i < s.len and s[i] == '[':      # up to the letter that ends the code
        inc i
        while i < s.len and s[i] in {' ' .. '?'}: inc i
        if i < s.len and s[i] in {'@' .. '~'}: inc i
    else:
      result.add s[i]
      inc i

proc waitForRoom(fd: int32): bool =
  ## The program may have made its stderr a file that does not wait. False if nobody reads it any more.
  var file: array[2, int32] = [fd, 4'i32]      # a `struct pollfd` with POLLOUT
  result = hostPoll(addr file, 1'u, -1'i32) > 0'i32 and (file[1] shr 16'i32) == 4'i32

proc writeMessage*(text: string) =
  var s = text
  let start = cast[int](s.toCString)
  var done = 0
  while done < s.len:
    let n = hostWrite(messageFile, cast[pointer](start + done), s.len - done)
    if n > 0: done += n
    elif n < 0 and hostErrno()[] == Interrupted: discard
    elif n < 0 and hostErrno()[] == int32(EAGAIN) and waitForRoom(messageFile): discard
    elif messageFile != 2'i32 and hostFcntl(messageFile, GetFlags, 0'i32) < 0'i32: messageFile = 2'i32
    else: return
