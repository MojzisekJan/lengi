## The compiler parses a module again only if its file is newer than the parsed one. After `mv`, `cp -p` or the unpacking
## of an archive a file can have other content and an older time, and then the old program would be checked. So lengi
## keeps a hash of the content of every module of the program, and removes the parsed file of a module that has changed.

import std / [syncio, dirs, paths, files, strutils]
import cheaders, cachefiles

const Name = "/sources.txt"

proc hostCreate(path: cstring; flags: int32; mode: uint32): int32 {.importc: "open", header: "<fcntl.h>".}
proc hostFlock(fd, operation: int32): int32 {.importc: "flock", header: "<sys/file.h>".}
proc hostClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}

proc hash(text: string): string =
  var h = 0xcbf29ce484222325'u64
  for c in items(text): h = (h xor uint64(ord(c))) * 0x100000001b3'u64
  result = $h

proc content(file: string): string =
  try: readFile(file) except: ""

proc lockFolder*(cache: string): int32 =
  ## Until `unlock` no other start of lengi compiles there or changes the files of the compiler. The compiler inherits the
  ## lock, so it also holds while the compiler goes on without lengi. -1 if there is no lock.
  const
    CreateFile = when defined(linux): 0o102'i32 else: 0x202'i32     # O_CREAT and O_RDWR
    Exclusive = 2'i32
  var name = cache & "/lock"
  result = hostCreate(name.toCString, CreateFile or NoFollow, 0o644'u32)
  if result >= 0'i32: discard hostFlock(result, Exclusive)

proc unlock*(lock: int32) =
  if lock >= 0'i32: discard hostClose(lock)

proc forgetChanged*(cache: string) =
  ## Before the compiler runs. The list may be a foreign one, so only a parsed file in the cache is removed.
  for line in splitLines(content(cache & Name)):
    let parts = line.split('\t')
    if parts.len != 3 or not parts[1].endsWith(".p.nif") or not isInside(parts[1], cache): continue
    if parts[0] != hash(content(parts[2])): discard tryRemoveFile(path(parts[1]))

proc noteSources*(cache: string) =
  ## After the compiler ran, also if it failed. A file that changed in the meantime is newer than the parsed one. A build
  ## file has `(do nifler (input "a.nim") (output "a.p.nif"))` for each module that is not from the library, each part
  ## on a line of its own.
  var text = ""
  try:
    for kind, file in walkDir(path(cache)):
      if not ($file).endsWith(".build.nif"): continue
      var source = ""
      var isParse = false
      for line in splitLines(content($file)):
        if line.contains("(do "): isParse = line.strip == "(do nifler"
        if not isParse: continue
        let names = quotedParts(line)
        if names.len == 0: continue
        if line.contains("(input "): source = names[0]
        elif line.contains("(output "): text.add hash(content(source)) & "\t" & names[0] & "\t" & source & "\n"
    if text != content(cache & Name): writeFile cache & Name, text
  except: discard
