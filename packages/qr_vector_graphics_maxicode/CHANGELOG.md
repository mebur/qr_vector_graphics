## 0.1.0

* `MaxiCode`, a MaxiCode symbol of hexagonal modules, with an encoder
  for modes 4 and 5 (`MaxiCode.encode`) and for the structured carrier
  messages of modes 2 and 3 (`MaxiCode.structuredCarrier`) and for reader
  initialisation (mode 6), in the fewest codewords (shifts, latches,
  locks into code sets C to E, 2SHIFTA and 3SHIFTA, numeric compaction
  of nine-digit runs), with an optional ECI (`eci: 26` for
  UTF-8; `MaxiCode.encodeText` writes a `String` in ISO 8859-1, or in
  whichever character set an ECI names takes the fewest codewords: ISO
  8859-2 to -16, Windows-1250 to -1256, Shift JIS, Big5, GB2312, EUC-KR,
  UTF-16 or UTF-8) and structured append, with `MaxiCode.encodeSequence` splitting
  data over up to 8 symbols; `encodeMaxiCode` draws it as
  hexagon outlines and a bullseye, and `MaxiCodeVectorGraphic`, which
  snaps the hexagons' vertical sides to device pixels, and
  `MaxiCodeBytesLoader` show it.
* Built on qr_vector_graphics' `encodeFilledPath` and
  `SymbolVectorGraphic`: `MaxiCodeVectorGraphic` extends the latter, and
  `MaxiCodeBytesLoader` extends `SymbolBytesLoader`.
