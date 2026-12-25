# expect: bad-conversion 3
import std/syncio
proc percent(part, whole: float): int = int(100.0 * part / whole)
echo percent(1.0, 4.0)
echo percent(0.0, 0.0)
