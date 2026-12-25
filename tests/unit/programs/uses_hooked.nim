import std / syncio
import hooked

let x = newHooked(5)
echo value(x)

proc main() =
  let y = newHooked(6)
  echo value(y)

main()
