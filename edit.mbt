///|
/// A scalar's unique source path, unmodified literal and 1-based line.
#derive(ToJson)
pub struct Field {
  path : String
  literal : String
  line : Int32
}

///|
/// Return scalar values in source order, preserving their original spelling.
pub fn fields(source : String) -> Array[Field] raise {
  let chars = source.to_array()
  parse_tokens(chars).scalars.map(fn(span) {
    Field::{
      path: span.path.render(),
      literal: String::from_array(chars[span.start:span.end]),
      line: span.line,
    }
  })
}

///|
fn missing_field(path : String) -> String {
  "no unique scalar at \{path}. Use fields to find repeated names and zero-based indices"
}

///|
pub fn get_scalar(source : String, path : String) -> String raise {
  let chars = source.to_array()
  for span in parse_tokens(chars).scalars {
    if span.path.render() == path {
      return String::from_array(chars[span.start:span.end])
    }
  }
  fail(missing_field(path))
}

///|
/// Validate a scalar in isolation so the argument cannot introduce another field.
fn validated_scalar(value : String) -> String raise {
  let clean = value.trim().to_owned()
  let parser = Parser::{
    tokens: lex(clean.to_array()),
    cursor: 0,
    lines: [],
    scalars: [],
  }
  guard !parser.tokens.any(fn(t) { t.kind is Comment }) else {
    fail("a replacement cannot add comments")
  }
  ignore(parser.scalar(Root, ""))
  guard parser.cursor == parser.tokens.length() else {
    fail("provide exactly one scalar value")
  }
  clean
}

///|
/// Replace existing literals in one pass. Validate every requested path before
/// returning anything, and preserve all surrounding comments and whitespace.
pub fn set_many(
  source : String,
  replacements : Map[String, String],
) -> String raise {
  guard !disabled(source) else { fail("file has a txtpbfmt disable directive") }
  guard !replacements.is_empty() else {
    fail("provide at least one replacement")
  }
  let chars = source.to_array()
  let parser = parse_tokens(chars)
  let pending = replacements.copy()
  let output = StringBuilder()
  let mut offset = 0
  for span in parser.scalars {
    let path = span.path.render()
    if pending.get(path) is Some(value) {
      let clean = validated_scalar(value) catch {
        err => fail("\{path}: \{err}")
      }
      output.write_string(String::from_array(chars[offset:span.start]))
      for gap in span.gaps {
        output.write_string(String::from_array(chars[gap.0:gap.1]))
      }
      output.write_string(clean)
      offset = span.end
      pending.remove(path)
    }
  }
  for path in pending.keys() {
    fail(missing_field(path))
  }
  output.write_string(String::from_array(chars[offset:]))
  let result = output.to_string()
  let after = parse_tokens(result.to_array())
  guard after.scalars.length() == parser.scalars.length() else {
    fail("replacement changes token boundaries")
  }
  result
}

///|
pub fn set_scalar(
  source : String,
  path : String,
  value : String,
) -> String raise {
  set_many(source, Map([(path, value)]))
}

///|
pub fn set_string(
  source : String,
  path : String,
  value : String,
) -> String raise {
  set_scalar(source, path, Json::string(value).stringify(escape_slash=false))
}
