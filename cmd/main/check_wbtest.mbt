///|
test "only a single dash denotes stdin" {
  assert_eq(input_label("-"), "<stdin>")
  assert_eq(input_label("./-"), "./-")
  assert_eq(input_label("demo.pbtxt"), "demo.pbtxt")
}

///|
test "check reports the right file for each kind of problem" {
  assert_eq(check_diagnostic("good.pbtxt", "n: 1\n"), None)
  assert_eq(
    check_diagnostic("bad.pbtxt", "name: '🛰\\q'\n"),
    Some("bad.pbtxt:1:9: unknown string escape"),
  )
  assert_eq(
    check_diagnostic("-", "x:1\n"),
    Some("<stdin>:1:3: formatting differs, run fmt"),
  )
  assert_eq(
    check_diagnostic("disabled.txtpb", "# txtpbfmt: disable\nx:0"),
    None,
  )
}
