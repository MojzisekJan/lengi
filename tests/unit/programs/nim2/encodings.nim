## std/encodings finds iconv in the C library by its name.
import std/encodings
let latin = convert("příliš žluťoučký", "ISO-8859-2", "UTF-8")
echo latin.len, " ", convert(latin, "UTF-8", "ISO-8859-2")
echo convert("a€", "UTF-16LE", "UTF-8").len
try: discard open("no such encoding", "UTF-8")
except EncodingError: echo "caught"
