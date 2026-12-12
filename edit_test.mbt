///|
test "edit one scalar, retaining all CRLF, non-BMP characters, spacing and comments" {
  let source = "# 🗺\r\nserver{port : 8080 # 8080\r\n  name: 'a' 'b'}\r\n"
  assert_eq(
    @textproto.set_scalar(source, "server.port", "9000"),
    "# 🗺\r\nserver{port : 9000 # 8080\r\n  name: 'a' 'b'}\r\n",
  )
  assert_eq(
    @textproto.set_string(source, "server.name", "a\n\"b\""),
    "# 🗺\r\nserver{port : 8080 # 8080\r\n  name: \"a\\n\\\"b\\\"\"}\r\n",
  )
}

///|
test "explicit list indexes and nested array messages" {
  let s = "hosts: [{id: 1}, {id: 2}]"
  assert_eq(
    @textproto.set_scalar(s, "hosts[1].id", "5"),
    "hosts: [{id: 1}, {id: 5}]",
  )
  assert_eq(@textproto.set_scalar("x: [0,1]", "x[0]", "5"), "x: [5,1]")
}

///|
test "reject ambiguous edits and multiple values" {
  for
    args in [
      ("x:1 x:2", "x", "3"),
      ("x:1", "y", "2"),
      ("x:1", "x", "3 y:false"),
      ("x:1", "x", "3 # tail"),
      ("# txtpbfmt: disable\nx:1", "x", "2"),
    ] {
    assert_true(
      (Some(@textproto.set_scalar(args.0, args.1, args.2)) catch { _ => None })
      is None,
    )
  }
}
