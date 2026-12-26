# A mark for a leak counts only with --leaks.
# lengi: known leak
proc f() =
  discard alloc0(8)
f()
