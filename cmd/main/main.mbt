///|
let usage =
  #|MoonTextProto — edit a Text Format file on stdout
  #|  fmt FILE                          Format with two-space indentation
  #|  check FILE [FILE ...]             Report the first problem per file
  #|  fields FILE                       List scalar paths, literals and lines as JSON
  #|  get FILE PATH                     Print the original literal for one path
  #|  diff FILE TARGET                  Generate a guarded patch for scalar changes
  #|  preview FILE PATCH.json           List validated changes without the full file
  #|  set-many FILE PATCH.json          Apply a literal or guarded JSON patch
  #|  set FILE PATH SCALAR              Use a TextProto scalar, e.g. server.port 8443
  #|  set-string FILE PATH TEXT         Quote TEXT as a string
  #|  --version                         Print the installed CLI version
  #|Use - to read FILE, TARGET or PATCH.json from stdin, at most once per command.
  #|PATH uses zero-based occurrence and list indices, e.g. endpoints[1].port.
  #|Patch entries accept literal strings or objects with expect, value or string.
  #|An expect-only entry checks a field without changing it. Empty patches are rejected.

///|
async fn read_input(path : String) -> String {
  if path == "-" {
    @stdio.stdin.text.read_all()
  } else {
    @fs.read_text(path)
  }
}

///|
fn input_label(path : String) -> String {
  if path == "-" {
    "<stdin>"
  } else {
    path
  }
}

///|
fn check_diagnostic(path : String, source : String) -> String? {
  let label = input_label(path)
  let problem = @textproto.check(source) catch {
    @textproto.SyntaxError(pos, message) =>
      return Some("\{label}:\{pos.line}:\{pos.column}: \{message}")
  }
  match problem {
    None => None
    Some({ line, column, }) =>
      Some("\{label}:\{line}:\{column}: formatting differs, run fmt")
  }
}

///|
/// Keep going after a file error, and never mix an OK with a failing batch.
async fn check_files(paths : ArrayView[String]) -> Unit {
  let mut stdin_seen = false
  for path in paths {
    if path == "-" {
      guard !stdin_seen else {
        @stdio.stderr.text.write("check can read stdin only once\n")
        @env.exit(1)
      }
      stdin_seen = true
    }
  }
  let mut failed = false
  for path in paths {
    let problem = check_diagnostic(path, read_input(path)) catch {
      err => Some("\{input_label(path)}: \{err}")
    }
    if problem is Some(message) {
      @stdio.stderr.text.write(message + "\n")
      failed = true
    }
  }
  if failed {
    @env.exit(1)
  }
  @stdio.stdout.text.write("OK\n")
}

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    ["--version"] => @stdio.stdout.text.write("MoonTextProto 0.2.0\n")
    [] | ["--help"] | ["-h"] | ["help"] =>
      @stdio.stdout.text.write(usage + "\n")
    ["fmt", path] =>
      @stdio.stdout.text.write(@textproto.format(read_input(path)))
    ["check", _, ..] => check_files(args[1:])
    ["fields", path] =>
      @stdio.stdout.text.write(
        ToJson::to_json(@textproto.fields(read_input(path))).stringify(indent=2) +
        "\n",
      )
    ["get", path, field] =>
      @stdio.stdout.text.write(
        @textproto.get_scalar(read_input(path), field) + "\n",
      )
    ["diff", path, target] => {
      guard path != "-" || target != "-" else {
        @stdio.stderr.text.write(
          "diff cannot read both FILE and TARGET from stdin\n",
        )
        @env.exit(1)
      }
      let original = @textproto.parse(read_input(path))
      let desired = @textproto.parse(read_input(target)) catch {
        @textproto.SyntaxError(pos, message) => {
          @stdio.stderr.text.write(
            "\{input_label(target)}:\{pos.line}:\{pos.column}: \{message}\n",
          )
          @env.exit(1)
        }
        err => raise err
      }
      let output = match original.diff(desired) {
        None => "{}"
        Some(patch) => ToJson::to_json(patch).stringify(indent=2)
      }
      @stdio.stdout.text.write(output + "\n")
    }
    ["set-many" | "preview", path, patch] => {
      guard path != "-" || patch != "-" else {
        @stdio.stderr.text.write(
          "\{args[0]} cannot read both FILE and PATCH.json from stdin\n",
        )
        @env.exit(1)
      }
      let values = @textproto.Patch::parse(read_input(patch)) catch {
        @textproto.InvalidPatch(message) => {
          @stdio.stderr.text.write("\{input_label(patch)}: \{message}\n")
          @env.exit(1)
        }
        err => raise err
      }
      let result = @textproto.parse(read_input(path)).apply_patch(values)
      if args[0] == "preview" {
        @stdio.stdout.text.write(
          ToJson::to_json(result.changes).stringify(indent=2) + "\n",
        )
      } else {
        @stdio.stdout.text.write(result.output)
      }
    }
    ["set", path, field, value] =>
      @stdio.stdout.text.write(
        @textproto.set_scalar(read_input(path), field, value),
      )
    ["set-string", path, field, value] =>
      @stdio.stdout.text.write(
        @textproto.set_string(read_input(path), field, value),
      )
    _ => {
      @stdio.stderr.text.write(usage + "\n")
      @env.exit(2)
    }
  }
}

///|
async fn main {
  let args = @env.args()[1:]
  run(args) catch {
    @textproto.SyntaxError(pos, message) => {
      @stdio.stderr.text.write(
        "\{input_label(args[1])}:\{pos.line}:\{pos.column}: \{message}\n",
      )
      @env.exit(1)
    }
    @textproto.MissingField(_)
    | @textproto.EditingDisabled
    | @textproto.PatchConflict(_, _)
    | @textproto.InvalidReplacement(_, _)
    | @textproto.InvalidPatch(_) as err => {
      @stdio.stderr.text.write("\{input_label(args[1])}: \{err}\n")
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}
