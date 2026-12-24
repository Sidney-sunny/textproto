///|
test "a generated patch carries the original spellings and keeps source layout" {
  let source = "# 📝\r\nsrv<port:80> srv{port:81} # test\r\nlabels:['a', 'b']\r\n"
  let target = "srv{port:80} srv<port:443> labels: ['a', 'qa'] # new"
  let doc = @textproto.parse(source)
  let patch = doc.diff(@textproto.parse(target)).unwrap()
  let encoded = ToJson::to_json(patch).stringify()
  let expected =
    #|{"srv[1].port":{"expect":"81","value":"443"},"labels[1]":{"expect":"'b'","value":"'qa'"}}
  assert_eq(encoded, expected)
  let edited = doc.apply_patch(@textproto.Patch::parse(encoded))
  assert_eq(
    edited.output,
    "# 📝\r\nsrv<port:80> srv{port:443} # test\r\nlabels:['a', 'qa']\r\n",
  )
  assert_eq(edited.changes.length(), 2)
  assert_eq(edited.changes[1].line, 3)
  assert_true(@textproto.diff(edited.output, target) is None)
  let rejected = try {
    ignore(@textproto.apply_patch(edited.output, encoded))
    false
  } catch {
    @textproto.PatchConflict("srv[1].port", 2) => true
    _ => false
  }
  assert_true(rejected)
}

///|
test "comparison ignores comments and layout, including inside split values" {
  let a = "n: - # sign\r\n 1 name:'a #' # x\r\n 'b' [pkg. key]:0"
  let b = "n:-1; name: 'a #''b', [pkg.key]: 0 # tail"
  assert_true(@textproto.diff(a, b) is None)
  assert_true(@textproto.diff(a, @textproto.format(a)) is None)
  assert_true(@textproto.diff("# comment", "") is None)
  assert_true(@textproto.diff("x:< > y: [ ]", "x {} y []") is None)
  assert_true(@textproto.diff("id:01", "id:1") is Some(_))
  assert_true(@textproto.diff("x:'a b'", "x:'a  b'") is Some(_))
}

///|
test "diff never inserts target comments into the original document" {
  let a = "n:- # sign\n 1 s:'one' # first\n 'two' # keep\n"
  let b = "n:- # other sign\n 2 s:'a' # target\n 'b'"
  let patch = @textproto.diff(a, b).unwrap()
  let result = @textproto.apply_patch(a, ToJson::to_json(patch).stringify())
  assert_eq(result.output, "n: # sign\n -2 s: # first\n 'a' 'b' # keep\n")
  assert_eq(result.changes[0].before, "- # sign\n 1")
  assert_eq(result.changes[0].after, "-2")
  assert_eq(result.changes[1].after, "'a' 'b'")
  assert_true(@textproto.diff(result.output, b) is None)
}

///|
test "diff refuses changes to structure even when scalar paths coincide" {
  for
    (a, b) in [
      ("n:1", "n:1 extra:2"),
      ("a:1 b:2", "b:2 a:1"),
      ("a:1 a:2", "a:[1,2]"),
      ("x{} n:1", "n:2"),
      ("x[]", "x{}"),
      ("x:[{},{}]", "x:[{}]"),
      ("x:{a{} b{}}", "x:{a{b{}}}"),
      ("h:[{x:1}]", "h:[{y:2}]"),
      ("x:[0,1]", "x:[0]"),
    ] {
    let failed = try {
      ignore(@textproto.diff(a, b))
      false
    } catch {
      @textproto.InvalidPatch(_) => true
      _ => false
    }
    assert_true(failed)
  }
}

///|
test "diff never returns a patch that cannot be applied to its source" {
  for
    (a, b) in [
      ("n:'a'other:2", "n:7 other:2"),
      ("# txtpbfmt: disable\nn:1", "n:2"),
    ] {
    let failed = try {
      ignore(@textproto.diff(a, b))
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
}

///|
test "diff keeps nested list indices, repeated names and bracketed paths distinct" {
  let original =
    #|row: [{[pkg. key]:1}, {[pkg.key]:2}]
    #|row: [{[pkg.key]:3}]
    #|detail { [ type.googleapis.com / google.protobuf.Int32Value ]: <value:7> }
  let target =
    #|row: [{[pkg.key]:1}, {[pkg.key]:4}]
    #|row: [{[pkg.key]:5}]
    #|detail { [type.googleapis.com/google.protobuf.Int32Value] { value:8 } }
  let doc = @textproto.parse(original)
  let patch = doc.diff(@textproto.parse(target)).unwrap()
  let result = doc.apply_patch(patch)
  assert_eq(result.changes.length(), 3)
  assert_eq(result.changes[0].path, "row[0][1].[pkg.key]")
  assert_eq(result.changes[1].path, "row[1][0].[pkg.key]")
  assert_eq(
    result.changes[2].path,
    "detail.[type.googleapis.com/google.protobuf.Int32Value].value",
  )
  assert_true(result.output.contains(" ]: <value:8>"))
  assert_true(@textproto.diff(result.output, target) is None)
}

///|
test "only changed paths are guarded and a new source keeps its own comments" {
  let initial = "id: 1\nport: 80 # old\n"
  let desired = "id: 1 port: 443"
  let patch = @textproto.diff(initial, desired).unwrap()
  let other = "# new\nid: 2\nport: 80 # local\n"
  let result = @textproto.parse(other).apply_patch(patch)
  assert_eq(result.output, "# new\nid: 2\nport: 443 # local\n")
  assert_eq(result.changes.length(), 1)
  assert_eq(result.changes[0].line, 3)
}
