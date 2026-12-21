///|
/// A one-based source position. Columns count Unicode code points.
#derive(Eq, ToJson)
pub(all) struct Position {
  line : Int32
  column : Int32
}

///|
/// Invalid TextProto input, with the offending position or the end of input.
pub(all) suberror SyntaxError {
  SyntaxError(Position, String)
}

///|
pub impl Show for SyntaxError with fn output(self, logger) {
  let SyntaxError(pos, message) = self
  logger <+ "\{pos.line}:\{pos.column}: \{message}"
}

///|
/// Resolve a lexer offset only on failure. A CRLF pair occupies one line break.
fn syntax_error(
  chars : Array[Char],
  offset : Int32,
  message : String,
) -> SyntaxError {
  let mut line = 1
  let mut start = 0
  for i in 0..<offset {
    if chars[i] == '\r' || chars[i] == '\n' {
      if chars[i] != '\n' || i == 0 || chars[i - 1] != '\r' {
        line += 1
      }
      start = i + 1
    }
  }
  SyntaxError({ line, column: offset - start + 1, }, message)
}

///|
/// Report the first difference from canonical formatting, or None if clean.
/// A standalone txtpbfmt disable directive skips checking just as in format.
pub fn check(source : String) -> Position? raise SyntaxError {
  let formatted = format(source)
  if source == formatted {
    return None
  }
  let mut line = 1
  let mut column = 1
  for pair in source.iter().zip(formatted.iter()) {
    if pair.0 != pair.1 {
      break
    }
    if pair.0 == '\n' {
      line += 1
      column = 1
    } else {
      column += 1
    }
  }
  Some({ line, column, })
}
