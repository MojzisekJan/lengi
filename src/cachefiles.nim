## The files that lengi and the compilers keep in `nimcache/lengi` of the current folder. The folder may come from
## somebody else: it can be a part of an archive, or a program could write there. With a link in it lengi would change a
## file elsewhere, and it writes there before the sandbox starts. So lengi does not use a folder with links.

import std / [strutils, dirs, paths, files, syncio]
import platform, report

type
  EntryKind = enum
    NoEntry, PlainFile, Folder,
    OtherEntry             ## a link, a file with a second name, a pipe or a device

const
  NoFollow* = when defined(linux): 0o400000'i32 else: 0x100'i32
    ## `O_NOFOLLOW`: `open` fails if the last part of the path is a link.
  CreateNew = when defined(linux): 0o301'i32 else: 0xa01'i32       # O_WRONLY, O_CREAT and O_EXCL

proc hostLstat(path: cstring; buf: pointer): int32 {.importc: "lstat", header: "<sys/stat.h>".}
proc hostCreate(path: cstring; flags: int32; mode: uint32): int32 {.importc: "open", header: "<fcntl.h>".}
proc hostClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc hostGetpid(): int32 {.importc: "getpid", header: "<unistd.h>".}

proc entryAt(name: string): EntryKind =
  const
    TypeMask = 0o170000
    FolderType = 0o040000
    FileType = 0o100000
  var name = name
  var info = default(array[32, uint64])      # a `struct stat` is smaller
  if hostLstat(name.toCString, cast[pointer](addr info[0])) != 0'i32: return NoEntry
  let parts = cast[ptr UncheckedArray[uint16]](addr info[0])
  let kind = int(parts[ModeInStat div 2]) and TypeMask
  result = if kind == FolderType: Folder
           elif kind == FileType and parts[LinksInStat div 2] == 1'u16: PlainFile
           else: OtherEntry

proc isPlainFolder*(name: string): bool = entryAt(name) == Folder

proc foreignIn(folder: string): string =
  ## The first entry in the folder that is neither a file of its own nor a folder, or "".
  var folders = @[folder]
  while folders.len > 0:
    let next = folders.pop()
    try:
      for _, file in walkDir(path(next)):
        case entryAt($file)
        of NoEntry, PlainFile: discard       # another run may have deleted it
        of Folder: folders.add $file
        of OtherEntry: return $file
    except: discard
  result = ""

proc prepareCache*(cache: string): string =
  ## Makes the folder, whose path begins in the current one. Returns "" or the error message.
  var found = ""
  var part = ""
  for i in 0 .. cache.len:
    if i == cache.len or cache[i] == '/':
      if entryAt(part) == OtherEntry:
        found = part
        break
    if i < cache.len: part.add cache[i]
  if found.len == 0:
    try: createDir path(cache)
    except: return "cannot create the folder " & cache & " here, start lengi in a folder with write permission"
    found = foreignIn(cache)
  result = if found.len == 0: ""
           else: printable(found) & " is a link or no plain file, so lengi does not use the folder. Delete " &
                 (if found.len < cache.len: printable(found) else: cache) & " and start again"

proc isInside*(file, cache: string): bool =
  file.startsWith(cache & "/") and not file.contains("/../") and not file.endsWith("/..")

proc createNew*(file: string; mode = 0o644'u32): bool =
  ## An empty file. A link of that name is replaced, and the file that it leads to stays as it is.
  discard tryRemoveFile(path(file))
  var name = file
  let fd = hostCreate(name.toCString, CreateNew, mode)
  result = fd >= 0'i32
  if result: discard hostClose(fd)

proc replaceFile*(file, text: string; mode = 0o644'u32): bool =
  ## As `createNew`, with a text. Another run that reads the file at this moment gets the old or the new one.
  let made = file & "-" & $hostGetpid()
  result = createNew(made, mode)
  if not result: return
  try:
    writeFile made, text
    moveFile path(made), path(file)
  except:
    discard tryRemoveFile(path(made))
    result = false
