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
fn quoted(chars : Array[Char], start : Int32, line : Int32) -> Int32 raise {
  let quote = chars[start]
  let mut i = start + 1
  while i < chars.length() {
    let ch = chars[i]
    i += 1
    if ch == quote {
      return i
    }
    if ch == '\r' || ch == '\n' || ch == '\u0000' {
      fail("line \{line}: control character in quoted string")
    }
    if ch != '\\' {
      continue
    }
    guard i < chars.length() else { fail("line \{line}: dangling escape") }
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
      continue
    }
    let width = match code {
      'x' | 'X' => 2
      'u' => 4
      'U' => 8
      _ => fail("line \{line}: unknown string escape")
    }
    let first = i
    while i < chars.length() &&
          i < first + width &&
          chars[i].is_ascii_hexdigit() {
      i += 1
    }
    guard i != first && (width == 2 || i == first + width) else {
      fail("line \{line}: incomplete hexadecimal escape")
    }
  }
  fail("line \{line}: unterminated quoted string")
}

///|
fn lex(chars : Array[Char]) -> Array[Token] raise {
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
        i += 1
      }
      Comment
    } else if ch == '"' || ch == '\'' {
      i = quoted(chars, i, line)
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
