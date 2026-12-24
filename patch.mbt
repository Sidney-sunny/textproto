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
fn patch_object(text : String) -> Map[String, Json] raise EditError {
  let patch = @json.parse(text, reject_duplicate_keys=true) catch {
    err => raise InvalidPatch("\{err}")
  }
  guard patch is Object(obj) else {
    raise InvalidPatch("expected a JSON object keyed by scalar paths")
  }
  guard !obj.is_empty() else {
    raise InvalidPatch("provide at least one patch entry")
  }
  obj
}

///|
/// Decode a literal-only patch. Use Patch::parse for objects with conditions
/// or plain text. Never discard a condition when returning a map.
pub fn parse_patch(text : String) -> Map[String, String] raise EditError {
  let obj = patch_object(text)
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
/// A JSON patch with optional exact source-literal conditions. Neither map
/// is exposed, so an already checked condition cannot be dropped by a caller.
struct Patch {
  expected : Map[String, String]
  replacements : Map[String, String]
}

///|
/// Accept a literal string or an object with expect, value and string keys.
/// An expect-only entry checks a path without writing it.
pub fn Patch::parse(text : String) -> Patch raise EditError {
  let expected = Map([])
  let replacements = Map([])
  for path, entry in patch_object(text) {
    match entry {
      String(literal) => replacements[path] = literal
      Object(options) => {
        guard !options.is_empty() else {
          raise InvalidPatch("\{path}: empty patch entry")
        }
        guard !(options.contains("value") && options.contains("string")) else {
          raise InvalidPatch("\{path}: choose either value or string")
        }
        for key, operand in options {
          guard operand is String(value) else {
            raise InvalidPatch("\{path}: \{key} must be a JSON string")
          }
          match key {
            "expect" => expected[path] = value
            "value" => replacements[path] = value
            "string" => replacements[path] = quote_string(value)
            _ => raise InvalidPatch("\{path}: unknown patch key \{key}")
          }
        }
      }
      _ =>
        raise InvalidPatch(
          "\{path}: expected a literal string or a patch object",
        )
    }
  }
  { expected, replacements, }
}

///|
/// Serialize a patch with plain text converted to quoted TextProto literals.
pub impl ToJson for Patch with fn to_json(self) {
  let result = Map([])
  for path, old in self.expected {
    let entry = Map([("expect", Json::string(old))])
    if self.replacements.get(path) is Some(value) {
      entry["value"] = Json::string(value)
    }
    result[path] = Json::object(entry)
  }
  for path, value in self.replacements {
    if !self.expected.contains(path) {
      result[path] = Json::string(value)
    }
  }
  Json::object(result)
}

///|
/// The expected literal did not match at this path and one-based source line.
/// Keep both the actual and expected values out of error messages.
pub(all) suberror PatchConflict {
  PatchConflict(String, Int32)
}

///|
pub impl Show for PatchConflict with fn output(self, logger) {
  let PatchConflict(path, line) = self
  logger <+ "line \{line}: \{path}: expected literal does not match"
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
  parser.consume_scalar() catch {
    SyntaxError(_, message) => raise InvalidReplacement(path, message)
  }
  guard parser.cursor == parser.tokens.length() else {
    raise InvalidReplacement(path, "provide exactly one scalar value")
  }
  clean
}
