///|
test "nested messages, angle brackets and ordered repeated fields" {
  let text = "# box\nname:'x # 1' # original\nbox:< w:2; h:4.0e-3 >\nitem:ON item:OFF"
  let formatted = @textproto.format(text)
  assert_eq(
    formatted, "# box\nname: 'x # 1'  # original\nbox {\n  w: 2\n  h: 4.0e-3\n}\nitem: ON\nitem: OFF\n",
  )
  assert_eq(@textproto.format(formatted), formatted)
}

///|
test "lists, extension fields and formatting escape hatch" {
  let input = "[example.ext] {values:[0x10, -3, 020, # hi\n 0.25f] more: [ {a:true}, {a:false} ]}"
  let out = @textproto.format(input)
  assert_eq(@textproto.format(out), out)
  assert_true(out.contains("020,  # hi"))
  let skip = "# txtpbfmt: disable\nkey:3"
  assert_eq(@textproto.format(skip), skip)
}

///|
test "reject incomplete or malformed input" {
  for
    text in [
      "name 7", "value: [] ]", "a { b: 3", "a: [1 2]", "x: 12foo", "q: { item: }",
      "x: 09", "x: 0x",
    ] {
    assert_true((Some(@textproto.format(text)) catch { _ => None }) is None)
  }
}

///|
test "message lists allow an omitted colon, scalar lists require one" {
  let fields = @textproto.format("nodes [ { id: 1 }, < id: 2 > ]")
  assert_eq(@textproto.format(fields), fields)
  for
    input in ["ids [1,2]", "ids: [1,]", "ids: [1, {id: 2}]", "ids: [{}, false]"] {
    assert_true((Some(@textproto.format(input)) catch { _ => None }) is None)
  }
}

///|
test "a standalone disable directive protects BOM and CR files from edits" {
  for
    source in [
      "\uFEFF# txtpbfmt: disable\r\nx:1\r\n", "x:1\r  # txtpbfmt: disable  \ry:2",
      "x:1\n\t# txtpbfmt: disable",
    ] {
    assert_eq(@textproto.format(source), source)
    assert_eq(@textproto.get_scalar(source, "x"), "1")
    assert_true(
      (Some(@textproto.set_scalar(source, "x", "2")) catch { _ => None })
      is None,
    )
  }
  let inline = "x:1 # txtpbfmt: disable\rtext:'# txtpbfmt: disable'"
  assert_eq(
    @textproto.format(inline),
    "x: 1  # txtpbfmt: disable\ntext: '# txtpbfmt: disable'\n",
  )
}

///|
test "format separators with independent comments on both sides" {
  let source = "ids: [1 # first\n, # next\n 2] # list\n; # end\nnode {} # empty\n, flag:true"
  let expected = "ids: [\n  1,  # first\n  # next\n  2\n]  # list\n# end\nnode {\n}  # empty\nflag: true\n"
  assert_eq(@textproto.format(source), expected)
  assert_eq(@textproto.format(expected), expected)
  assert_eq(
    @textproto.set_scalar(source, "ids[1]", "3"),
    source.replace(old=" 2]", new=" 3]"),
  )
}

///|
test "comments do not relax the rules for list separators" {
  let input = "nodes [{x: 1}\n # between\n, <x: 2>]"
  assert_eq(@textproto.get_scalar(input, "nodes[1].x"), "2")
  let formatted = @textproto.format(input)
  assert_true(formatted.contains("},\n  # between\n  {"))
  assert_eq(@textproto.format(formatted), formatted)
  for bad in ["x:[1 # a\n,]", "x:[1 # a\n;2]", "x:[1 # a\n2]", "x:1 # a\n,;"] {
    assert_true((Some(@textproto.format(bad)) catch { _ => None }) is None)
  }
}

///|
test "numeric literals follow Text Format spelling independently of machine range" {
  for
    literal in [
      "0", "-0", "- 077", "0Xabcdef", "0.5", "-.5e+20f", "1.", "1.e-2", "10F", "-inf",
      "-INFINITY", "nan", "1e100000", "18446744073709551615",
    ] {
    let source = "n: " + literal
    assert_eq(@textproto.get_scalar(source, "n"), literal)
    assert_eq(@textproto.set_scalar("n: 0", "n", literal), source)
  }
  for
    literal in [
      "00.5", "09e1", "01f", "0x", "-09", ".", "-.", "1e", "1e--3", "1e+", "1.2.3",
      "+1", "1_2", "12name", "--1",
    ] {
    assert_true(
      (Some(@textproto.format("n: " + literal)) catch { _ => None }) is None,
    )
    assert_true(
      (Some(@textproto.set_scalar("n: 0", "n", literal)) catch { _ => None })
      is None,
    )
  }
}
