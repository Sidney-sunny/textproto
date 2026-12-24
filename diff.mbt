///|
/// Generate a guarded patch for the scalar differences between two snapshots.
/// Layout and comments are ignored. Spelling, including quotes, is significant.
/// Returning None means that no scalar needs to change.
pub fn Document::diff(
  self : Document,
  target : Document,
) -> Patch? raise EditError {
  let mismatch = "diff requires matching field order, message structure and list lengths"
  for i, (node, line) in self.shape {
    guard i < target.shape.length() else {
      raise InvalidPatch(
        "\{mismatch} (target ended before source line \{line})",
      )
    }
    let (other, other_line) = target.shape[i]
    guard node == other else {
      raise InvalidPatch(
        "\{mismatch} (source line \{line}, target line \{other_line})",
      )
    }
  }
  if self.shape.length() < target.shape.length() {
    let (_, line) = target.shape[self.shape.length()]
    raise InvalidPatch("\{mismatch} (source ended before target line \{line})")
  }
  let expected = Map([])
  let replacements = Map([])
  for path, before in self.index {
    let after = target.index[path]
    if before.literal != after.literal {
      expected[path] = self.get_scalar(path)
      replacements[path] = after.literal
    }
  }
  if replacements.is_empty() {
    return None
  }
  // A syntactically valid target may still require adding a separator or
  // activating an inline disable directive in the original document.
  ignore(self.set_many(replacements))
  Some({ expected, replacements, })
}

///|
/// Compare two sources with the same structure and field order.
pub fn diff(source : String, target : String) -> Patch? raise {
  parse(source).diff(parse(target))
}
