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

///|
test "documents support independent lookups and edits against the same source" {
  let source = "server{port:1} server{port:2} # 🛰\r\nlabels:['a','b']"
  let doc = @textproto.parse(source)
  assert_eq(doc.get_scalar("server[1].port"), "2")
  let fields = doc.fields()
  assert_eq(
    fields.map(fn(f) { f.path }).join(","),
    "server[0].port,server[1].port,labels[0],labels[1]",
  )
  fields.clear()
  assert_eq(doc.fields().length(), 4)
  let json =
    #|{"labels[1]":"\"qa\"","server[1].port":"9443"}
  let patch = @textproto.parse_patch(json)
  let updated = doc.set_many(patch)
  assert_eq(
    updated, "server{port:1} server{port:9443} # 🛰\r\nlabels:['a',\"qa\"]",
  )
  assert_eq(updated, @textproto.set_many(source, patch))
  assert_eq(doc.get_scalar("server[1].port"), "2")
  assert_eq(doc.get_scalar("labels[1]"), "'b'")
  assert_eq(
    doc.set_many(Map([("labels[0]", "'c'")])),
    source.replace(old="'a'", new="'c'"),
  )
}

///|
test "parse_patch rejects duplicate decoded keys and non-string or empty patches" {
  for
    invalid in [
      "[]", "null", "{}", "{\"p\":3}", "{\"p\":false}", "{\"p\":{}}", "{\"p\":\"1\",\"\\u0070\":\"2\"}",
      "{\"p\":\"1\"",
    ] {
    let rejected = try {
      ignore(@textproto.parse_patch(invalid))
      false
    } catch {
      @textproto.InvalidPatch(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "rejected edits name their field and leave the document unchanged" {
  let doc = @textproto.parse("x: 1 x: 2 y: 'ok'")
  for
    value in [
      "", "'\\uD800'", "\uFEFF13", "1 y: true", "[]", "3 # note", "01.2",
    ] {
    let rejected = try {
      ignore(doc.set_many(Map([("x[1]", "7"), ("y", value)])))
      false
    } catch {
      @textproto.InvalidReplacement("y", _) => true
      _ => false
    }
    assert_true(rejected)
  }
  let missing = try {
    ignore(doc.get_scalar("x"))
    false
  } catch {
    @textproto.MissingField("x") => true
    _ => false
  }
  assert_true(missing)
  assert_eq(doc.get_scalar("x[1]"), "2")
  assert_eq(doc.get_scalar("y"), "'ok'")
}

///|
test "replacing a quoted token cannot merge with the next field name" {
  let source = "a:'x'b:2"
  assert_eq(@textproto.set_string(source, "a", "ok"), "a:\"ok\"b:2")
  assert_true(
    (Some(@textproto.set_scalar(source, "a", "7")) catch { _ => None }) is None,
  )
  assert_eq(@textproto.set_scalar("a:'x'[ext]:2", "a", "7"), "a:7[ext]:2")
}

///|
test "plain text quoting is safe inside a batch" {
  let text = "a🛰/\"\\\n\t\r\u0000#b"
  let literal = @textproto.quote_string(text)
  let updated = @textproto.parse("x: 1").set_many(Map([("x", literal)]))
  assert_eq(updated, @textproto.set_string("x: 1", "x", text))
  assert_eq(@textproto.get_scalar(updated, "x"), literal)
  assert_eq(literal, "\"a🛰/\\\"\\\\\\n\\t\\r\\u0000#b\"")
}

///|
test "a disabled document is readable but rejects batch edits" {
  let doc = @textproto.parse("# txtpbfmt: disable\nn:3")
  assert_eq(doc.get_scalar("n"), "3")
  let rejected = try {
    ignore(doc.set_many(Map([("n", "4")])))
    false
  } catch {
    @textproto.EditingDisabled => true
    _ => false
  }
  assert_true(rejected)
}

///|
test "preserve multiple comment gaps in a batch without copying plain gaps" {
  let source = "a:'x''y' # one\r\n 'z' # two\r\n  'q' b:- # sign\r\n  3"
  let doc = @textproto.parse(source)
  assert_eq(doc.get_scalar("a"), "'x''y' # one\r\n 'z' # two\r\n  'q'")
  let edited = doc.set_many(Map([("b", "4"), ("a", "'new'")]))
  assert_eq(edited, "a: # one\r\n  # two\r\n  'new' b: # sign\r\n  4")
  let formatted = @textproto.format(edited)
  assert_eq(@textproto.format(formatted), formatted)
  assert_eq(@textproto.get_scalar(formatted, "a"), "'new'")
  assert_eq(@textproto.get_scalar(formatted, "b"), "4")
}

///|
test "an inline disable comment stays inline when the preceding token is replaced" {
  let source = "name:\r\n  'one' # txtpbfmt: disable\r\n  'two'\r\nport: 80\r\n"
  let result = @textproto.set_string(source, "name", "new")
  assert_eq(
    result, "name:\r\n  \"new\" # txtpbfmt: disable\r\n  \r\nport: 80\r\n",
  )
  assert_eq(@textproto.get_scalar(result, "name"), "\"new\"")
  assert_eq(
    @textproto.set_scalar(result, "port", "443"),
    result.replace(old="80", new="443"),
  )
  let split = "name:'a' # keep\n 'b' # txtpbfmt: disable\n 'c'\nids:[\n - # txtpbfmt: disable\n 3,4]"
  let edited = @textproto.set_many(
    split,
    Map([("ids[0]", "5"), ("name", "'ok'")]),
  )
  assert_eq(
    edited, "name: # keep\n 'ok' # txtpbfmt: disable\n \nids:[\n 5 # txtpbfmt: disable\n ,4]",
  )
  assert_eq(@textproto.get_scalar(edited, "ids[0]"), "5")
  assert_eq(@textproto.get_scalar(edited, "ids[1]"), "4")
  assert_eq(@textproto.get_scalar(edited, "name"), "'ok'")
  assert_true(@textproto.check(@textproto.format(edited)) is None)
}

///|
test "batch validation distinguishes hexadecimal escapes from literal backslashes" {
  let doc = @textproto.parse("port:80 label:'old'")
  let failed = try {
    ignore(doc.set_many(Map([("port", "443"), ("label", "'\\X41'")])))
    false
  } catch {
    @textproto.InvalidReplacement("label", _) => true
    _ => false
  }
  assert_true(failed)
  assert_eq(doc.get_scalar("port"), "80")
  assert_eq(doc.set_many(Map([("label", "'\\x41'")])), "port:80 label:'\\x41'")
  assert_eq(
    @textproto.set_string("label:0", "label", "\\X41"),
    "label:\"\\\\X41\"",
  )
}
