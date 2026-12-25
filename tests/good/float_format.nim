# Floats as text, special values and conversions.
import std/[syncio, math]

proc main =
  for x in [0.0, -0.0, 1.0, 0.1, 1.5e300, 5.0e-324, 123456789.125, -2.0 / 3.0, 1.0e16]:
    echo x
  let zero = 0.0
  echo 1.0 / zero, " ", -1.0 / zero, " ", zero / zero == zero / zero
  echo int(3.99), " ", int(-3.99), " ", float32(0.1)
  echo sqrt(2.0), " ", floor(-1.5), " ", pow(2.0, 0.5)
  echo cast[uint64](1.0), " ", cast[float](0x4009_21FB_5444_2D18'u64)

main()
