///|
/// Errors applying a patch or looking up a scalar. SyntaxError is reserved
/// for invalid TextProto source, not for invalid replacement arguments.
pub(all) suberror EditError {
  EditingDisabled
  MissingField(String)
  InvalidPatch(String)
  InvalidReplacement(String, String)
}

///|
pub impl Show for EditError with fn output(self, logger) {
  match self {
    EditingDisabled => logger <+ "file has a txtpbfmt disable directive"
    MissingField(path) =>
      logger <+
        "no unique scalar at \{path}. Use fields to find repeated names and zero-based indices"
    InvalidPatch(message) => logger <+ "\{message}"
    InvalidReplacement(path, message) => logger <+ "\{path}: \{message}"
  }
}

///|
/// Decode the CLI's set-many JSON object, rejecting duplicate decoded keys.
/// set_many validates the paths and TextProto literals against the document.
pub fn parse_patch(text : String) -> Map[String, String] raise EditError {
  let patch = @json.parse(text, reject_duplicate_keys=true) catch {
    err => raise InvalidPatch("\{err}")
  }
  guard patch is Object(obj) else {
    raise InvalidPatch(
      "expected a JSON object mapping field paths to literal strings",
    )
  }
  guard !obj.is_empty() else {
    raise InvalidPatch("provide at least one replacement")
  }
  let values = Map([])
  for path, literal in obj {
    guard literal is String(value) else {
      raise InvalidPatch(
        "\{path}: write the TextProto literal as a JSON string",
      )
    }
    values[path] = value
  }
  values
}

///|
/// Validate a scalar in isolation so the argument cannot introduce another field.
fn validated_scalar(path : String, value : String) -> String raise EditError {
  let clean = value.trim().to_owned()
  guard !clean.is_empty() && !clean.has_prefix("\uFEFF") else {
    raise InvalidReplacement(
      path, "expected a scalar without a byte order mark",
    )
  }
  let parser = Parser::new(clean.to_array()) catch {
    SyntaxError(_, message) => raise InvalidReplacement(path, message)
  }
  guard !parser.tokens.any(fn(t) { t.kind is Comment }) else {
    raise InvalidReplacement(path, "a replacement cannot add comments")
  }
  ignore(parser.scalar(Root, "")) catch {
    SyntaxError(_, message) => raise InvalidReplacement(path, message)
  }
  guard parser.cursor == parser.tokens.length() else {
    raise InvalidReplacement(path, "provide exactly one scalar value")
  }
  clean
}
