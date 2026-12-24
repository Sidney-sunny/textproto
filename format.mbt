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
  let output = StringBuilder()
  self.write_to(output)
  output.to_string()
}

///|
fn FieldPath::write_to(self : FieldPath, output : StringBuilder) -> Unit {
  match self {
    Root => ()
    Index(parent, i) => {
      parent.write_to(output)
      output <+ "[\{i}]"
    }
    Key(parent, name, ordinal, siblings) => {
      if !(parent is Root) {
        parent.write_to(output)
        output.write_char('.')
      }
      output.write_string(name)
      if siblings[name] > 1 {
        output <+ "[\{ordinal}]"
      }
    }
  }
}

///|
priv struct Span {
  line : Int32
  start : Int32
  end : Int32
  literal : String
  gaps : Array[(Int32, Int32)]
  // Number of preserved comment gaps to write before the replacement.
  gaps_before : Int32
}

///|
/// A preorder description of the tree. Scalar paths alone cannot distinguish
/// a repeated field from a list with matching indices, or see empty messages.
#derive(Eq)
priv enum NodeShape {
  Scalar(Int32, String)
  Message(Int32, String)
  List(Int32, String)
}

///|
priv struct Parser {
  input : Array[Char]
  tokens : Array[Token]
  mut cursor : Int32
  formatting : Bool
  lines : Array[String]
  scalars : Array[(FieldPath, Span)]
  shape : Array[(NodeShape, Int32)]
}

///|
fn Parser::new(
  input : Array[Char],
  formatting~ : Bool = false,
) -> Parser raise SyntaxError {
  {
    input,
    tokens: lex(input),
    cursor: 0,
    formatting,
    lines: [],
    scalars: [],
    shape: [],
  }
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
fn Parser::emit(
  self : Parser,
  indent : String,
  lead : String,
  text : String,
) -> Unit {
  if self.formatting {
    self.lines.push(indent + lead + text)
  }
}

///|
fn Parser::append(self : Parser, suffix : String) -> Unit {
  let index = self.lines.length() - 1
  self.lines[index] = self.lines[index] + suffix
}

///|
fn Parser::comments(self : Parser, indent : String, inline_ok : Bool) -> Unit {
  if !self.formatting {
    self.cursor = self.next_non_comment()
    return
  }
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
  let keep_separator = self.formatting &&
    found &&
    next > self.cursor &&
    next + 1 < self.tokens.length() &&
    self.tokens[next + 1].text.trim_end() == disable_directive
  if self.formatting && in_list && found && !keep_separator {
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
/// Consume exactly one scalar, including comments between its tokens.
/// A bare replacement uses the same grammar without any output or index.
fn Parser::consume_scalar(self : Parser) -> Unit raise SyntaxError {
  let token = self.take()
  match token.kind {
    Literal =>
      while true {
        let next = self.next_non_comment()
        if next >= self.tokens.length() || !(self.tokens[next].kind is Literal) {
          break
        }
        self.cursor = next + 1
      }
    Word => {
      let mut value = token.text
      if value == "-" {
        self.cursor = self.next_non_comment()
        guard self.cursor < self.tokens.length() else {
          raise self.error("incomplete scalar")
        }
        let digits = self.take()
        guard digits.kind is Word else {
          raise syntax_error(self.input, digits.start, "expected a number")
        }
        value += digits.text
      }
      guard bare_scalar(value) else {
        raise syntax_error(self.input, token.start, "invalid scalar \{value}")
      }
    }
    _ => raise syntax_error(self.input, token.start, "expected a scalar")
  }
}

///|
fn Parser::scalar_text(
  self : Parser,
  start : Int32,
  indent : String,
  comments~ : Bool,
) -> String {
  let first = self.tokens[start]
  if self.cursor == start + 1 {
    return first.text
  }
  let output = StringBuilder()
  output.write_string(first.text)
  let continuation = "\n" + indent + "  "
  let mut previous = first
  for i in (start + 1)..<self.cursor {
    let token = self.tokens[i]
    if token.kind is Comment {
      if !comments {
        continue
      }
      output.write_string(
        if previous.line == token.line {
          "  "
        } else {
          continuation
        },
      )
      output.write_string(token.text.trim_end().to_owned())
    } else {
      if previous.kind is Comment {
        output.write_string(continuation)
      } else if previous.kind is Literal {
        output.write_char(' ')
      }
      output.write_string(token.text)
    }
    previous = token
  }
  output.to_string()
}

///|
/// Record each complete gap containing a comment, including original line
/// endings. Plain gaps between quoted tokens disappear with the old value.
fn Parser::scalar_span(self : Parser, start : Int32) -> Span {
  let first = self.tokens[start]
  let gaps = []
  let mut anchor = None
  let mut last = start
  for i in (start + 1)..<self.cursor {
    if !(self.tokens[i].kind is Comment) {
      if last + 1 < i {
        // Removing the preceding piece must not turn an inline marker into
        // a standalone directive. The first gap may still follow a colon,
        // opening bracket or comma on the same line.
        let has_prefix = gaps.is_empty() &&
          start > 0 &&
          self.tokens[start - 1].line == first.line
        let needs_value = !has_prefix &&
          self.tokens[last + 1].text.trim_end() == disable_directive
        if needs_value && anchor is None {
          anchor = Some(gaps.length())
        }
        gaps.push((self.tokens[last].end, self.tokens[i].start))
      }
      last = i
    }
  }
  {
    line: first.line,
    start: first.start,
    end: self.tokens[last].end,
    literal: self.scalar_text(start, "", comments=false),
    gaps,
    gaps_before: anchor.unwrap_or(gaps.length()),
  }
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
        self.cursor += 1
        if !self.formatting {
          continue
        }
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
  if !self.formatting && self.cursor < self.tokens.length() {
    let name = match path {
      Key(_, name, _, _) => name
      _ => "" // A list element has no field name.
    }
    let node : NodeShape = match open {
      "{" | "<" => Message(depth, name)
      "[" => List(depth, name)
      _ => Scalar(depth, name)
    }
    self.shape.push((node, self.tokens[self.cursor].line))
  }
  if open == "{" || open == "<" {
    self.cursor += 1
    let close = if open == "{" { "}" } else { ">" }
    self.emit(indent, lead, "{")
    self.comments(indent + "  ", true)
    self.fields(depth + 1, path, close)
    self.emit(indent, "", "}")
  } else if !in_list && self.more("[") {
    if self.more("]") {
      self.emit(indent, lead, "[]")
      return
    }
    self.emit(indent, lead, "[")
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
    self.emit(indent, "", "]")
  } else {
    let start = self.cursor
    self.consume_scalar()
    if self.formatting {
      self.emit(indent, lead, self.scalar_text(start, indent, comments=true))
    } else {
      self.scalars.push((path, self.scalar_span(start)))
    }
  }
}

///|
/// Skip the optional colon and any surrounding comments. Only the formatter
/// needs to replay these comments after we know which field syntax to use.
fn Parser::field_prefix(
  self : Parser,
  name : String,
  display : String,
  indent : String,
  path : FieldPath,
) -> String raise SyntaxError {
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
  if !self.formatting {
    return ""
  }
  let header = if message { display } else { display + ":" }
  if after_name != before_colon || self.cursor != after_colon {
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
    let prefix = self.field_prefix(name, display, indent, path)
    self.value(prefix, path, depth, false)
    ignore(self.separator(indent, in_list=false))
  }
  if !end.is_empty() {
    self.cursor += 1
  }
}

///|
fn parse_tokens(
  input : Array[Char],
  formatting~ : Bool = false,
) -> Parser raise SyntaxError {
  let p = Parser::new(input, formatting~)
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
  let result = parse_tokens(source.to_array(), formatting=true)
  if result.lines.is_empty() {
    ""
  } else {
    result.lines.join("\n") + "\n"
  }
}
