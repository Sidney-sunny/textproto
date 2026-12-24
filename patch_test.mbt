///|
test "guarded edits, literal entries and plain strings share one ordered preview" {
  let source = "n: 1  # keep\r\nhost: 'old'\r\nx: [10,20]\r\n"
  let json =
    #|{"x[1]":"21","host":{"string":"a\"b\\c\n🛰","expect":"'old'"},"n":{"expect":"1","value":"  2 "},"x[0]":{"expect":"10"}}
  let doc = @textproto.parse(source)
  let patch = @textproto.Patch::parse(json)
  let result = doc.apply_patch(patch)
  let quoted = @textproto.quote_string("a\"b\\c\n🛰")
  assert_eq(result.output, "n: 2  # keep\r\nhost: \{quoted}\r\nx: [10,21]\r\n")
  assert_eq(result.changes.length(), 3)
  let rows = result.changes
  assert_eq(rows.map(fn(row) { row.path }).join(","), "n,host,x[1]")
  assert_eq(rows[0].line, 1)
  assert_eq(rows[0].before, "1")
  assert_eq(rows[0].after, "2")
  assert_eq(rows[1].line, 2)
  assert_eq(rows[1].before, "'old'")
  assert_eq(rows[1].after, quoted)
  assert_eq(rows[2].line, 3)
  assert_eq(rows[2].before, "20")
  assert_eq(rows[2].after, "21")
  assert_eq(doc.get_scalar("n"), "1")
  let encoded = ToJson::to_json(patch).stringify()
  assert_eq(@textproto.apply_patch(source, encoded).output, result.output)
}

///|
test "conditions prevent stale writes without printing either literal" {
  let json =
    #|{"srv[1].port":"443","srv[1].name":{"expect":"'canary'"}}
  let source = "srv{name:'a' port:80}\nsrv{name:'prod' port:80}"
  let doc = @textproto.parse(source)
  let patch = @textproto.Patch::parse(json)
  let conflict = try {
    ignore(doc.apply_patch(patch))
    false
  } catch {
    @textproto.PatchConflict(path, line) as err => {
      assert_eq(path, "srv[1].name")
      assert_eq(line, 2)
      assert_false("\{err}".contains("prod"))
      assert_false("\{err}".contains("canary"))
      true
    }
    _ => false
  }
  assert_true(conflict)
  assert_eq(doc.get_scalar("srv[1].port"), "80")
  let matched = source.replace(old="prod", new="canary")
  assert_eq(
    @textproto.parse(matched).apply_patch(patch).output,
    "srv{name:'a' port:80}\nsrv{name:'canary' port:443}",
  )
}

///|
test "matching assertions and no-op replacements have no changes" {
  let input = "\uFEFFvalue:  010 # keep\r\n"
  for
    patch in [
      "{\"value\":{\"expect\":\"010\"}}", "{\"value\":\" 010 \"}", "{\"value\":{\"expect\":\"010\",\"value\":\"010\"}}",
    ] {
    let result = @textproto.apply_patch(input, patch)
    assert_eq(result.output, input)
    assert_true(result.changes.is_empty())
  }
  let decimal = "{\"value\":{\"expect\":\"8\"}}"
  assert_true(
    (Some(@textproto.apply_patch(input, decimal)) catch { _ => None }) is None,
  )
}

///|
test "patch objects reject unknown, duplicate, empty and ambiguous operands" {
  for
    invalid in [
      "null", "{}", "[]", "{\"n\":false}", "{\"n\":{}}", "{\"n\":{\"value\":\"2\",\"string\":\"two\"}}",
      "{\"n\":{\"value\":\"2\",\"expect\":1}}", "{\"n\":{\"expect\":null}}", "{\"n\":{\"string\":[]}}",
      "{\"n\":{\"values\":\"2\"}}", "{\"n\":{\"expect\":\"1\",\"\\u0065xpect\":\"1\"}}",
      "{\"n\":\"2\",\"\\u006e\":{\"string\":\"two\"}}",
    ] {
    assert_true(
      (Some(@textproto.Patch::parse(invalid)) catch { _ => None }) is None,
    )
  }
  let guarded = "{\"n\":{\"expect\":\"1\",\"value\":\"2\"}}"
  assert_true(
    (Some(@textproto.parse_patch(guarded)) catch { _ => None }) is None,
  )
  let empty = @textproto.apply_patch("x:1", "{\"x\":{\"string\":\"\"}}")
  assert_eq(empty.output, "x:\"\"")
}

///|
test "invalid replacements, missing guards and disabled files reject the whole patch" {
  let source = "n: 1  x:2 x:3"
  for
    patch in [
      "{\"n\":\"4\",\"x\":{\"expect\":\"2\"}}", "{\"n\":\"4\",\"y\":{\"expect\":\"2\"}}",
      "{\"n\":\"4\",\"x[0]\":{\"value\":\"3 other:true\"}}", "{\"n\":\"4\",\"x[0]\":{\"value\":\"2 # new\"}}",
    ] {
    assert_true(
      (Some(@textproto.apply_patch(source, patch)) catch { _ => None }) is None,
    )
  }
  let disabled = @textproto.parse("# txtpbfmt: disable\n" + source)
  let guarded = @textproto.Patch::parse(
    "{\"n\":{\"expect\":\"1\",\"value\":\"2\"}}",
  )
  assert_true((Some(disabled.apply_patch(guarded)) catch { _ => None }) is None)
}
