///|
test "a hash in a string is data and CRLF counts once" {
  let input = "name: '李🎵#局部' # 注释\r\nmore: \"a\\\"b\""
  let tokens = lex(input.to_array())
  assert_eq(tokens[2].text, "'李🎵#局部'")
  assert_true(tokens[2].kind is Literal)
  assert_true(tokens[3].kind is Comment)
  assert_eq(tokens[4].line, 2)
  assert_eq(
    String::from_array(input.to_array()[tokens[6].start:tokens[6].end]),
    "\"a\\\"b\"",
  )
}

///|
test "bad escapes and unterminated strings fail" {
  for source in ["'message", "'a\nb'", "'\\x'", "'\\uD0'", "'\\q'"] {
    assert_true((Some(lex(source.to_array())) catch { _ => None }) is None)
  }
}

///|
test "escape boundaries respect byte and Unicode scalar ranges" {
  for
    source in [
      "'\\0\\37\\3779'", "'\\xF\\xff'", "'\\uD7FF\\ue000'", "'\\U0001F30D\\U0010ffff'",
    ] {
    assert_eq(lex(source.to_array())[0].text, source)
  }
  for
    source in [
      "'\\400'", "'\\777'", "'\\uD800'", "'\\udfff'", "'\\U0000D800'", "'\\U00110000'",
      "'\\Uffffffff'", "# bad\u0000comment",
    ] {
    assert_true((Some(lex(source.to_array())) catch { _ => None }) is None)
  }
}
