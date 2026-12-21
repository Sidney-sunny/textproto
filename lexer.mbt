///|
priv enum Kind {
  Word
  Literal
  Punctuation
  Comment
}

///|
priv struct Token {
  kind : Kind
  text : String
  line : Int32
  start : Int32
  end : Int32
}

///|
fn quoted(chars : Array[Char], start : Int32) -> Int32 raise SyntaxError {
  let quote = chars[start]
  let mut i = start + 1
  while i < chars.length() {
    let ch = chars[i]
    i += 1
    if ch == quote {
      return i
    }
    if ch == '\r' || ch == '\n' || ch == '\u0000' {
      raise syntax_error(chars, i - 1, "control character in quoted string")
    }
    if ch != '\\' {
      continue
    }
    let escape = i - 1
    guard i < chars.length() else {
      raise syntax_error(chars, escape, "dangling escape")
    }
    let code = chars[i]
    i += 1
    if "abfnrtv\\?'\"".contains_char(code) {
      continue
    }
    if code.is_ascii_octdigit() {
      let stop = i + 2
      while i < chars.length() && i < stop && chars[i].is_ascii_octdigit() {
        i += 1
      }
      if i == stop && code > '3' {
        raise syntax_error(chars, escape, "octal escape exceeds one byte")
      }
      continue
    }
    let width = match code {
      'x' | 'X' => 2
      'u' => 4
      'U' => 8
      _ => raise syntax_error(chars, escape, "unknown string escape")
    }
    let first = i
    while i < chars.length() &&
          i < first + width &&
          chars[i].is_ascii_hexdigit() {
      i += 1
    }
    guard i != first && (width == 2 || i == first + width) else {
      raise syntax_error(chars, escape, "incomplete hexadecimal escape")
    }
    if width != 2 {
      // Check the scalar range without overflowing on an eight-digit escape.
      let mut value = 0
      for j in first..<i {
        let digit = if chars[j].is_ascii_digit() {
          chars[j].to_int() - '0'.to_int()
        } else {
          chars[j].to_ascii_lowercase().to_int() - 'a'.to_int() + 10
        }
        value = value * 16 + digit
        guard value <= 0x10ffff else {
          raise syntax_error(chars, escape, "Unicode escape out of range")
        }
      }
      if value >= 0xd800 && value <= 0xdfff {
        raise syntax_error(chars, escape, "Unicode escape is a surrogate")
      }
    }
  }
  raise syntax_error(chars, start, "unterminated quoted string")
}

///|
fn lex(chars : Array[Char]) -> Array[Token] raise SyntaxError {
  let tokens = []
  let mut i = 0
  let mut line = 1
  let punct = "{}<>[]:,;"
  while i < chars.length() {
    let ch = chars[i]
    if i == 0 && ch == '\uFEFF' {
      i += 1
      continue
    }
    if ch.is_ascii_whitespace() {
      if ch == '\n' ||
        (ch == '\r' && (i + 1 == chars.length() || chars[i + 1] != '\n')) {
        line += 1
      }
      i += 1
      continue
    }
    let start = i
    let kind = if ch == '#' {
      while i < chars.length() && chars[i] != '\n' && chars[i] != '\r' {
        if chars[i] == '\u0000' {
          raise syntax_error(chars, i, "NUL in comment")
        }
        i += 1
      }
      Comment
    } else if ch == '"' || ch == '\'' {
      i = quoted(chars, i)
      Literal
    } else if punct.contains_char(ch) {
      i += 1
      Punctuation
    } else {
      while i < chars.length() &&
            !chars[i].is_ascii_whitespace() &&
            !punct.contains_char(chars[i]) &&
            !"#\"'".contains_char(chars[i]) {
        i += 1
      }
      Word
    }
    tokens.push(Token::{
      kind,
      text: String::from_array(chars[start:i]),
      line,
      start,
      end: i,
    })
  }
  tokens
}
