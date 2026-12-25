# expect: use-after-free 10
proc fopen(path, mode: cstring): nil pointer {.importc: "fopen", header: "<stdio.h>".}
proc fclose(f: pointer): cint {.importc: "fclose", header: "<stdio.h>".}
proc fputs(s: cstring; f: pointer): cint {.importc: "fputs", header: "<stdio.h>".}

proc main() =
  let f = fopen(cstring"/dev/null", cstring"w")
  if f != nil:
    discard fclose(f)
    discard fputs(cstring"late", f)

main()
