import std/strutils
proc unusedOne(x: int): string = $x
proc pick(n: int): string =
  if n > 3:
    result = "many"
  else:
    result = "few".toUpperAscii
  for i in 0 .. 2:
    if i == 9:
      echo "nine"
echo pick(1)
