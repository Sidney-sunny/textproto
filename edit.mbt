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
  ignore(parser.scalar("value"))
  guard parser.cursor == parser.tokens.length() else {
    fail("provide exactly one scalar value")
  }
  clean
}

///|
/// Replace the original character span without reformatting any adjacent text.
pub fn set_scalar(
  source : String,
  path : String,
  value : String,
) -> String raise {
  guard !disabled(source) else { fail("file has a txtpbfmt disable directive") }
  let clean = validated_scalar(value)
  let chars = source.to_array()
  let parser = parse_tokens(chars)
  let hits = parser.scalars.filter(item => item.0 == path)
  guard !hits.is_empty() else { fail("no scalar at \{path}") }
  guard hits.length() == 1 else {
    fail("ambiguous field \{path} (\{hits.length()} values)")
  }
  let (_, start, end) = hits[0]
  let output = String::from_array(chars[:start]) +
    clean +
    String::from_array(chars[end:])
  ignore(parse_tokens(output.to_array()))
  output
}

///|
pub fn set_string(
  source : String,
  path : String,
  value : String,
) -> String raise {
  set_scalar(source, path, Json::string(value).stringify(escape_slash=false))
}
