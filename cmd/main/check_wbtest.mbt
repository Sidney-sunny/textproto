///|
test "format differences use one-based lines and Unicode character columns" {
  assert_eq(difference_position(" x:1", "x: 1\n"), (1, 1))
  assert_eq(difference_position("# 标题\nx:1\n", "# 标题\nx: 1\n"), (2, 3))
  assert_eq(difference_position("x: '🗺' # a", "x: '🗺'  # a\n"), (1, 8))
}

///|
test "format differences include line endings and either input ending early" {
  assert_eq(difference_position("x: 1\r\n", "x: 1\n"), (1, 5))
  assert_eq(difference_position("x: 1", "x: 1\n"), (1, 5))
  assert_eq(difference_position("x: 1\n\n", "x: 1\n"), (2, 1))
}
