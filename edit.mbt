///|
/// A scalar's unique source path, unmodified literal and 1-based line.
#derive(ToJson)
pub struct Field {
  path : String
  literal : String
  line : Int32
}

///|
/// An immutable snapshot indexed by scalar path. Methods always refer to
/// this source, even after returning an edited string.
struct Document {
  input : Array[Char]
  index : Map[String, Span]
  editing_disabled : Bool
}

///|
/// Parse once for repeated lookups or several independent edits.
pub fn parse(source : String) -> Document raise SyntaxError {
  let input = source.to_array()
  let parser = parse_tokens(input)
  let index = Map([])
  // Sibling counts are final now. Map iteration retains insertion order.
  for (path, span) in parser.scalars {
    index[path.render()] = span
  }
  { input, index, editing_disabled: disabled(source), }
}

///|
/// Return scalar values in source order, preserving their original spelling.
pub fn Document::fields(self : Document) -> Array[Field] {
  let result = []
  for path, span in self.index {
    result.push(Field::{
      path,
      literal: String::from_array(self.input[span.start:span.end]),
      line: span.line,
    })
  }
  result
}

///|
/// List the scalar paths and original literals in source order.
pub fn fields(source : String) -> Array[Field] raise SyntaxError {
  parse(source).fields()
}

///|
/// Read one exact path. A repeated name without its index is ambiguous.
pub fn Document::get_scalar(
  self : Document,
  path : String,
) -> String raise EditError {
  guard self.index.get(path) is Some(span) else { raise MissingField(path) }
  String::from_array(self.input[span.start:span.end])
}

///|
/// Read the original TextProto literal, including its quotes if present.
pub fn get_scalar(source : String, path : String) -> String raise {
  parse(source).get_scalar(path)
}

///|
/// Validate all edits against the same snapshot, then splice in source order.
/// A quoted value can touch the next field name. Replacing it with a bare
/// word would join the two tokens, so reject that edit before writing.
pub fn Document::set_many(
  self : Document,
  replacements : Map[String, String],
) -> String raise EditError {
  guard !self.editing_disabled else { raise EditingDisabled }
  guard !replacements.is_empty() else {
    raise InvalidPatch("provide at least one replacement")
  }
  let edits = []
  for path, value in replacements {
    guard self.index.get(path) is Some(span) else { raise MissingField(path) }
    let clean = validated_scalar(path, value)
    if span.gaps_before == span.gaps.length() &&
      span.end < self.input.length() &&
      (
        self.input[span.end].is_ascii_alphabetic() ||
        self.input[span.end] == '_'
      ) &&
      !clean.has_suffix("'") &&
      !clean.has_suffix("\"") {
      raise InvalidReplacement(
        path, "replacement would merge with the next field",
      )
    }
    edits.push((span, clean))
  }
  edits.sort_by_key(fn(edit) { edit.0.start })
  let output = StringBuilder()
  let mut offset = 0
  for (span, clean) in edits {
    output.write_string(String::from_array(self.input[offset:span.start]))
    for gap in span.gaps[:span.gaps_before] {
      output.write_string(String::from_array(self.input[gap.0:gap.1]))
    }
    output.write_string(clean)
    for gap in span.gaps[span.gaps_before:] {
      output.write_string(String::from_array(self.input[gap.0:gap.1]))
    }
    offset = span.end
  }
  output.write_string(String::from_array(self.input[offset:]))
  let result = output.to_string()
  guard !disabled(result) else {
    raise InvalidPatch("edit would activate a txtpbfmt disable directive")
  }
  result
}

///|
/// Apply one or more scalar replacements without reformatting other text.
pub fn set_many(
  source : String,
  replacements : Map[String, String],
) -> String raise {
  guard !disabled(source) else { raise EditingDisabled }
  parse(source).set_many(replacements)
}

///|
/// Replace one literal with a TextProto scalar, preserving surrounding text.
pub fn set_scalar(
  source : String,
  path : String,
  value : String,
) -> String raise {
  set_many(source, Map([(path, value)]))
}

///|
/// Quote plain text as a TextProto string for use in a patch.
pub fn quote_string(value : String) -> String {
  Json::string(value).stringify(escape_slash=false)
}

///|
/// Replace a scalar with quoted, escaped plain text.
pub fn set_string(
  source : String,
  path : String,
  value : String,
) -> String raise {
  set_scalar(source, path, quote_string(value))
}
