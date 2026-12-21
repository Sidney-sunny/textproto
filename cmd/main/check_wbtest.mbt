///|
test "only a single dash denotes stdin" {
  assert_eq(input_label("-"), "<stdin>")
  assert_eq(input_label("./-"), "./-")
  assert_eq(input_label("demo.pbtxt"), "demo.pbtxt")
}
