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

///|
test "occurrences address parent messages before selecting a nested scalar" {
  let source = "# 🧪\r\nserver{host:'a'} server{port:4 port:5} server{}\r\n"
  let details = @textproto.fields(source)
  assert_eq(
    details.map(fn(f) { f.path }).join(","),
    "server[0].host,server[1].port[0],server[1].port[1]",
  )
  assert_eq(details[0].line, 2)
  assert_eq(details[0].literal, "'a'")
  assert_eq(@textproto.get_scalar(source, "server[1].port[1]"), "5")
  assert_eq(
    @textproto.set_scalar(source, "server[1].port[0]", "99"),
    source.replace(old="port:4", new="port:99"),
  )
  for
    field in [
      "server.host", "server[1].port", "server[2].port", "server[0].port",
    ] {
    assert_true(
      (Some(@textproto.get_scalar(source, field)) catch { _ => None }) is None,
    )
  }
}

///|
test "occurrences, list indexes and extension names compose" {
  let text = "[pkg.key] { row: [{x: 1}, {x: 2}] row: {x: 3} } name:'📝'  'test'"
  assert_eq(@textproto.get_scalar(text, "[pkg.key].row[0][1].x"), "2")
  assert_eq(@textproto.get_scalar(text, "[pkg.key].row[1].x"), "3")
  assert_eq(@textproto.get_scalar(text, "name"), "'📝'  'test'")
}

///|
test "multi-edit validates everything and does not mutate the patch" {
  let text = "x: 1 # payload\r\nx: 2  y: -0.5"
  let updates = Map([("y", "1e4"), ("x[0]", "3000")])
  assert_eq(
    @textproto.set_many(text, updates),
    "x: 3000 # payload\r\nx: 2  y: 1e4",
  )
  assert_eq(updates.length(), 2)
  for
    patch in [
      Map([]),
      Map([("x[0]", "5"), ("x", "4")]),
      Map([("x[0]", "5"), ("y", "3 z: false")]),
    ] {
    assert_true(
      (Some(@textproto.set_many(text, patch)) catch { _ => None }) is None,
    )
  }
}

///|
test "concatenated strings keep comments through format and edit" {
  let input = "box { name: 'ex'  # first\r\n # 保留\r\n 'ample' '!' # last\r\n }\r\n"
  let fmt = @textproto.format(input)
  assert_eq(
    fmt, "box {\n  name: 'ex'  # first\n    # 保留\n    'ample' '!'  # last\n}\n",
  )
  assert_eq(@textproto.format(fmt), fmt)
  assert_eq(
    @textproto.get_scalar(input, "box.name"),
    "'ex'  # first\r\n # 保留\r\n 'ample' '!'",
  )
  let result = @textproto.set_string(input, "box.name", "done")
  assert_eq(
    result, "box { name:   # first\r\n # 保留\r\n \"done\" # last\r\n }\r\n",
  )
  assert_eq(@textproto.get_scalar(result, "box.name"), "\"done\"")
  assert_true(
    (Some(@textproto.set_scalar(input, "box.name", "'x' # comment\n'y'")) catch {
      _ => None
    })
    is None,
  )
}

///|
test "a sign and numeric literal allow comments between lexical tokens" {
  let original = "values: [- # note\n 1.5, - 2, 3]"
  let formatted = @textproto.format(original)
  assert_eq(@textproto.format(formatted), formatted)
  let edited = @textproto.set_scalar(original, "values[0]", "4")
  assert_eq(edited, "values: [ # note\n 4, - 2, 3]")
  assert_true(
    (Some(@textproto.format("f: - # no digits")) catch { _ => None }) is None,
  )
}
