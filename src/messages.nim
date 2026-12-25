## Where lengi writes its reports and messages: to the stderr that it was started with. The program may send descriptor
## 2 somewhere else, as a child process does whose output is captured, and nobody would see the report. So a run keeps
## a duplicate under a high number. For the program that number is a closed descriptor, except in `/proc/self/fd`.

import platform

const GetFlags = 1'i32       ## the command of `fcntl` that only works for an open descriptor

{.feature: "assumeSync".}      # lengi has one thread

var messageFile = 2'i32

proc hostFcntl(fd, command, least: int32): int32 {.importc: "fcntl", header: "<fcntl.h>".}
proc hostWrite(fd: int32; data: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
proc hostIsatty(fd: int32): int32 {.importc: "isatty", header: "<unistd.h>".}

proc duplicate(fd: int32) =
  ## Descriptor 2 is used if there is none, for example because few open files are allowed.
  messageFile = 2'i32
  for least in [1000'i32, 200'i32, 20'i32]:
    let copy = hostFcntl(fd, DupFdCloexec, least)
    if copy >= 0'i32:
      messageFile = copy
      return

proc keepStderr*() =
  ## At the start of a run.
  duplicate 2'i32

proc visible*(fd: int32): int32 {.inline.} =
  ## The descriptor for a call of the program, -1 instead of the duplicate.
  if fd == messageFile and fd > 2'i32: -1'i32 else: fd

proc makeRoom*(fd: int32) =
  ## The program is about to use this number for a descriptor of its own, by `dup2`.
  if visible(fd) != fd: duplicate fd

proc messagesOnTerminal*(): bool = hostIsatty(messageFile) != 0'i32

proc writeMessage*(text: string) =
  var s = text
  let start = cast[int](s.toCString)
  var done = 0
  while done < s.len:
    let n = hostWrite(messageFile, cast[pointer](start + done), s.len - done)
    if n > 0: done += n
    elif messageFile != 2'i32 and hostFcntl(messageFile, GetFlags, 0'i32) < 0'i32: messageFile = 2'i32
    else: return
