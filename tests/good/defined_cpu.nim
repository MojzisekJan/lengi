{.feature: "totalWhens".}
import std/syncio
proc show =
  when defined(x86_64):
    echo "x86_64"
  else:
    echo "other"
show()
