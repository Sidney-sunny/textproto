///|
test "format differences use one-based lines and Unicode character columns" {
  assert_true(@textproto.check(" x:1") is Some({ line: 1, column: 1, }))
  assert_true(
    @textproto.check("# 标题\nx:1\n") is Some({ line: 2, column: 3, }),
  )
  assert_true(
    @textproto.check("x: '🗺' # a") is Some({ line: 1, column: 8, }),
  )
  assert_true(@textproto.check("x: 1\n") is None)
  assert_true(@textproto.check("# txtpbfmt: disable\nbroken {}:") is None)
}

///|
test "format differences include line endings and either input ending early" {
  assert_true(@textproto.check("x: 1\r\n") is Some({ line: 1, column: 5, }))
  assert_true(@textproto.check("x: 1") is Some({ line: 1, column: 5, }))
  assert_true(@textproto.check("x: 1\n\n") is Some({ line: 2, column: 1, }))
}

///|
test "syntax errors point to the offending token, escape or end of input" {
  for
    (source, line, column) in [
      ("a: 1\r\nb 2", 2, 3),
      ("# one\rbox {\r  a: 1\r", 4, 1),
      ("s: '🗺' q: 09", 1, 11),
      ("s: '🗺\\q'", 1, 6),
      ("x: [1,\r\n  {a: 1}]", 2, 3),
      ("x: [1 2]", 1, 7),
      ("a: 1\nz:", 2, 3),
      ("x: - # digits?", 1, 15),
      ("x: 'open", 1, 4),
    ] {
    let position = try {
      ignore(@textproto.format(source))
      None
    } catch {
      @textproto.SyntaxError(pos, _) => Some((pos.line, pos.column))
    }
    assert_eq(position, Some((line, column)))
  }
}
