///|
/// A shared sibling counter is complete after the enclosing message was parsed.
/// An earlier sibling can then acquire [0] without re-scanning the file.
priv enum FieldPath {
  Root
  Key(FieldPath, String, Int32, Map[String, Int32])
  Index(FieldPath, Int32)
}

///|
fn FieldPath::render(self : FieldPath) -> String {
  match self {
    Root => ""
    Index(parent, i) => parent.render() + "[\{i}]"
    Key(parent, name, ordinal, siblings) => {
      let prefix = match parent {
        Root => ""
        _ => parent.render() + "."
      }
      if siblings[name] > 1 {
        prefix + name + "[\{ordinal}]"
      } else {
        prefix + name
      }
    }
  }
}

///|
priv struct Span {
  line : Int32
  start : Int32
  end : Int32
  gaps : Array[(Int32, Int32)]
}

///|
priv struct Parser {
  input : Array[Char]
  tokens : Array[Token]
  mut cursor : Int32
  lines : Array[String]
  scalars : Array[(FieldPath, Span)]
}

///|
fn Parser::new(input : Array[Char]) -> Parser raise SyntaxError {
  { input, tokens: lex(input), cursor: 0, lines: [], scalars: [], }
}

///|
fn Parser::error(self : Parser, message : String) -> SyntaxError {
  let at = if self.cursor < self.tokens.length() {
    self.tokens[self.cursor].start
  } else {
    self.input.length()
  }
  syntax_error(self.input, at, message)
}

///|
fn Parser::next_text(self : Parser) -> String {
  if self.cursor < self.tokens.length() {
    self.tokens[self.cursor].text
  } else {
    ""
  }
}

///|
fn Parser::take(self : Parser) -> Token raise SyntaxError {
  guard self.cursor < self.tokens.length() else {
    raise self.error("unexpected end of input")
  }
  let token = self.tokens[self.cursor]
  self.cursor += 1
  token
}

///|
fn Parser::more(self : Parser, value : String) -> Bool {
  if self.next_text() != value {
    return false
  }
  self.cursor += 1
  true
}

///|
fn Parser::append(self : Parser, suffix : String) -> Unit {
  let index = self.lines.length() - 1
  self.lines[index] = self.lines[index] + suffix
}

///|
fn Parser::comments(self : Parser, indent : String, inline_ok : Bool) -> Unit {
  while self.cursor < self.tokens.length() &&
        self.tokens[self.cursor].kind is Comment {
    let token = self.tokens[self.cursor]
    if inline_ok &&
      self.cursor > 0 &&
      self.tokens[self.cursor - 1].line == token.line &&
      !self.lines.is_empty() {
      self.append("  " + token.text.trim_end().to_owned())
    } else {
      self.lines.push(indent + token.text.trim_end().to_owned())
    }
    self.cursor += 1
  }
}

///|
fn identifier(word : StringView) -> Bool {
  word =~ re"^[a-zA-Z_][a-zA-Z0-9_]*$"
}

///|
/// Match the Text Format numeric grammar without converting through Double.
/// Only octal integers may have multiple leading zeros.
fn bare_scalar(word : String) -> Bool {
  if identifier(word) {
    return true
  }
  lexmatch word {
    re"^-?0[xX][0-9a-fA-F]+$" => true
    re"^-?0[0-7]+$" => true
    re"^-?(0|[1-9][0-9]*)([.][0-9]*)?([eE][+\-]?[0-9]+)?[fF]?$" => true
    re"^-?[.][0-9]+([eE][+\-]?[0-9]+)?[fF]?$" => true
    _ => ["-inf", "-infinity", "-nan"].contains(word.to_lower())
  }
}

///|
fn Parser::next_non_comment(self : Parser) -> Int32 {
  let mut next = self.cursor
  while next < self.tokens.length() && self.tokens[next].kind is Comment {
    next += 1
  }
  next
}

///|
/// Put a list comma on the value, before any trailing comment. When both
/// sides have comments, start a new line for the one after the separator.
fn Parser::separator(self : Parser, indent : String, in_list~ : Bool) -> Bool {
  let next = self.next_non_comment()
  let found = next < self.tokens.length() &&
    (
      self.tokens[next].text == "," ||
      (!in_list && self.tokens[next].text == ";")
    )
  // If both sides have comments, keep the separator as an anchor for
  // an inline disable marker. It must never become a standalone directive.
  let keep_separator = found &&
    next > self.cursor &&
    next + 1 < self.tokens.length() &&
    self.tokens[next + 1].text.trim_end() == disable_directive
  if in_list && found && !keep_separator {
    self.append(",")
  }
  let inline_ok = self.cursor == next
  self.comments(indent, true)
  if found {
    if keep_separator {
      self.lines.push(indent + self.tokens[next].text)
    }
    self.cursor += 1
    self.comments(indent, inline_ok || keep_separator)
  }
  found
}

///|
/// Comments are legal between adjacent string tokens or after a minus sign.
/// Retain those gaps so a later edit never deletes a user's annotation.
fn Parser::interior_comments(
  self : Parser,
  output : StringBuilder,
  indent : String,
  gaps : Array[(Int32, Int32)],
) -> Unit raise SyntaxError {
  let before = self.tokens[self.cursor - 1]
  let next = self.next_non_comment()
  guard next < self.tokens.length() else {
    raise syntax_error(self.input, self.input.length(), "incomplete scalar")
  }
  gaps.push((before.end, self.tokens[next].start))
  let continuation = "\n" + indent + "  "
  while self.cursor < next {
    let comment = self.take()
    output.write_string(
      if before.line == comment.line {
        "  "
      } else {
        continuation
      },
    )
    output.write_string(comment.text.trim_end().to_owned())
  }
  output.write_string(continuation)
}

///|
fn Parser::scalar(
  self : Parser,
  path : FieldPath,
  indent : String,
) -> String raise SyntaxError {
  let token = self.take()
  let output = StringBuilder()
  output.write_string(token.text)
  let gaps = []
  match token.kind {
    Literal =>
      while true {
        let next = self.next_non_comment()
        if next >= self.tokens.length() || !(self.tokens[next].kind is Literal) {
          break
        }
        if next == self.cursor {
          output.write_char(' ')
        } else {
          self.interior_comments(output, indent, gaps)
        }
        output.write_string(self.take().text)
      }
    Word => {
      let mut value = token.text
      if value == "-" {
        if self.cursor < self.tokens.length() &&
          self.tokens[self.cursor].kind is Comment {
          self.interior_comments(output, indent, gaps)
        }
        let digits = self.take()
        guard digits.kind is Word else {
          raise syntax_error(self.input, digits.start, "expected a number")
        }
        value += digits.text
        output.write_string(digits.text)
      }
      guard bare_scalar(value) else {
        raise syntax_error(self.input, token.start, "invalid scalar \{value}")
      }
    }
    _ => raise syntax_error(self.input, token.start, "expected a scalar")
  }
  self.scalars.push(
    (
      path,
      Span::{
        line: token.line,
        start: token.start,
        end: self.tokens[self.cursor - 1].end,
        gaps,
      },
    ),
  )
  output.to_string()
}

///|
/// A bracketed name can be an extension or an expanded Any type URL.
/// The prefix allows URL characters and percent escapes, the final part
/// must always be a qualified Protobuf type name.
fn bracket_name(key : String) -> Bool {
  let name = match key.rev_split_once("/") {
    None => key[:]
    Some((prefix, name)) => {
      guard !prefix.has_prefix("/") &&
        prefix =~ re"^([a-zA-Z0-9_.~!$&()*+,;=/\-]|%[a-fA-F0-9]{2})+$" else {
        return false
      }
      name
    }
  }
  name.split(".").all(identifier)
}

///|
fn Parser::field_name(
  self : Parser,
  indent : String,
) -> (String, String) raise SyntaxError {
  let first = self.take()
  if first.text == "[" {
    let parts = StringBuilder()
    let mut display = "["
    let mut printed = 0
    while !self.more("]") {
      if self.cursor == self.tokens.length() {
        raise self.error("missing closing ] in field name")
      }
      let part = self.tokens[self.cursor]
      if part.kind is Comment {
        if part.text.trim_end() == disable_directive {
          // Keep this comment attached to the preceding name fragment.
          let prefix = parts.to_string()
          self.lines.push(
            indent +
            display +
            prefix[printed:].to_owned() +
            "  " +
            disable_directive,
          )
          printed = prefix.length()
          display = "  "
        } else {
          self.lines.push(indent + part.text.trim_end().to_owned())
        }
        self.cursor += 1
      } else if part.kind is Word || part.text == "," || part.text == ";" {
        parts.write_string(part.text)
        self.cursor += 1
      } else {
        raise self.error("unexpected token in field name")
      }
    }
    let key = parts.to_string()
    guard bracket_name(key) else {
      raise syntax_error(
        self.input,
        first.start,
        "malformed extension or Any name",
      )
    }
    return ("[\{key}]", display + key[printed:].to_owned() + "]")
  }
  guard first.kind is Word && identifier(first.text) else {
    raise syntax_error(
      self.input,
      first.start,
      "expected a field name, found \{first.text}",
    )
  }
  (first.text, first.text)
}

///|
fn Parser::value(
  self : Parser,
  lead : String,
  path : FieldPath,
  depth : Int32,
  in_list : Bool,
) -> Unit raise SyntaxError {
  guard depth < 96 else { raise self.error("nesting limit exceeded") }
  let indent = "  ".repeat(depth)
  let open = self.next_text()
  if open == "{" || open == "<" {
    self.cursor += 1
    let close = if open == "{" { "}" } else { ">" }
    self.lines.push(indent + lead + "{")
    self.comments(indent + "  ", true)
    self.fields(depth + 1, path, close)
    self.lines.push(indent + "}")
  } else if !in_list && self.more("[") {
    if self.more("]") {
      self.lines.push(indent + lead + "[]")
      return
    }
    self.lines.push(indent + lead + "[")
    self.comments(indent + "  ", true)
    let mut index = 0
    let messages = self.next_text() == "{" || self.next_text() == "<"
    while self.next_text() != "]" {
      let item_message = self.next_text() == "{" || self.next_text() == "<"
      guard item_message == messages else {
        raise self.error("a list cannot mix messages and scalars")
      }
      self.value("", Index(path, index), depth + 1, true)
      index += 1
      if !self.separator(indent + "  ", in_list=true) {
        break
      }
      guard self.next_text() != "]" else {
        raise self.error("trailing comma inside a list")
      }
    }
    guard self.more("]") else {
      raise self.error(
        "expected a comma or closing bracket in \{path.render()}",
      )
    }
    self.lines.push(indent + "]")
  } else {
    let value = self.scalar(path, indent)
    self.lines.push(indent + lead + value)
  }
}

///|
fn Parser::fields(
  self : Parser,
  depth : Int32,
  parent : FieldPath,
  end : String,
) -> Unit raise SyntaxError {
  let siblings = Map([])
  let indent = "  ".repeat(depth)
  self.comments(indent, false)
  while self.next_text() != end {
    guard self.cursor < self.tokens.length() else {
      raise self.error("missing closing \{end}")
    }
    let (name, display) = self.field_name(indent)
    let occurrence = siblings.get(name).unwrap_or(0)
    siblings[name] = occurrence + 1
    let path = FieldPath::Key(parent, name, occurrence, siblings)
    let after_name = self.cursor
    self.cursor = self.next_non_comment()
    let before_colon = self.cursor
    let colon = self.more(":")
    let after_colon = self.cursor
    self.cursor = self.next_non_comment()
    let message = self.next_text() == "{" || self.next_text() == "<"
    if name.contains("/") && !message {
      raise self.error("expected a message for Any field \{name}")
    }
    let mut lookahead = self.cursor + 1
    while lookahead < self.tokens.length() &&
          self.tokens[lookahead].kind is Comment {
      lookahead += 1
    }
    let messages = self.next_text() == "[" &&
      lookahead < self.tokens.length() &&
      ["{", "<", "]"].contains(self.tokens[lookahead].text)
    guard message || colon || messages else {
      raise self.error("expected ':' after \{path.render()}")
    }
    let header = if message { display } else { display + ":" }
    let prefix = if after_name != before_colon || self.cursor != after_colon {
      let keep_colon = colon &&
        after_name < before_colon &&
        self.cursor > after_colon &&
        self.tokens[after_colon].text.trim_end() == disable_directive
      self.lines.push(indent + (if keep_colon { display } else { header }))
      self.cursor = after_name
      self.comments(indent + "  ", true)
      if colon {
        self.cursor += 1
        if keep_colon {
          self.lines.push(indent + ":")
        }
        self.comments(indent + "  ", keep_colon || after_name == before_colon)
      }
      if message || self.next_text() == "[" {
        ""
      } else {
        "  "
      }
    } else {
      header + " "
    }
    self.value(prefix, path, depth, false)
    ignore(self.separator(indent, in_list=false))
  }
  if !end.is_empty() {
    self.cursor += 1
  }
}

///|
fn parse_tokens(input : Array[Char]) -> Parser raise SyntaxError {
  let p = Parser::new(input)
  p.fields(0, Root, "")
  p
}

///|
let disable_directive = "# txtpbfmt: disable"

///|
fn disabled(source : String) -> Bool {
  if !source.contains(disable_directive) {
    return false
  }
  // Match the lexer's leading BOM and LF, CRLF or bare CR line boundaries.
  let content = source.strip_prefix("\uFEFF").unwrap_or(source[:])
  for chunk in content.split("\r") {
    for line in chunk.split("\n") {
      if line.trim() == disable_directive {
        return true
      }
    }
  }
  false
}

///|
/// Canonical two-space indentation with comments and field order preserved.
pub fn format(source : String) -> String raise SyntaxError {
  if disabled(source) {
    return source
  }
  let result = parse_tokens(source.to_array())
  if result.lines.is_empty() {
    ""
  } else {
    result.lines.join("\n") + "\n"
  }
}
