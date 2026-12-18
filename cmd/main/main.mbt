///|
let usage =
  #|MoonTextProto — edit a Text Format file on stdout
  #|  fmt FILE                          Format with two-space indentation
  #|  check FILE                        Report the first formatting difference
  #|  fields FILE                       List scalar paths, literals and lines as JSON
  #|  get FILE PATH                     Print the original literal for one path
  #|  set-many FILE PATCH.json          Apply a JSON object of path to literal string
  #|  set FILE PATH SCALAR              Use a TextProto scalar, e.g. server.port 8443
  #|  set-string FILE PATH TEXT         Quote TEXT as a string
  #|Use - to read FILE or PATCH.json from stdin, at most once per command.
  #|PATH uses zero-based occurrence and list indices, e.g. endpoints[1].port.

///|
async fn read_input(path : String) -> String {
  if path == "-" {
    @stdio.stdin.text.read_all()
  } else {
    @fs.read_text(path)
  }
}

///|
/// Count Unicode scalars in the shared prefix. A missing final newline
/// differs at the position just after the last character of the input.
fn difference_position(source : String, formatted : String) -> (Int32, Int32) {
  let mut line = 1
  let mut column = 1
  for pair in source.iter().zip(formatted.iter()) {
    if pair.0 != pair.1 {
      break
    }
    if pair.0 == '\n' {
      line += 1
      column = 1
    } else {
      column += 1
    }
  }
  (line, column)
}

///|
fn patch_values(text : String) -> Map[String, String] raise {
  guard @json.parse(text, reject_duplicate_keys=true) is Object(obj) else {
    fail("expected a JSON object mapping field paths to literal strings")
  }
  let values = Map([])
  for path, literal in obj {
    guard literal is String(value) else {
      fail("\{path}: write the TextProto literal as a JSON string")
    }
    values[path] = value
  }
  values
}

///|
async fn run(args : ArrayView[String]) -> Unit {
  match args {
    [] | ["--help"] | ["-h"] | ["help"] => println(usage)
    ["fmt", path] =>
      @stdio.stdout.text.write(@textproto.format(read_input(path)))
    ["check", path] => {
      let source = read_input(path)
      let formatted = @textproto.format(source)
      guard formatted == source else {
        let (line, column) = difference_position(source, formatted)
        let label = if path == "-" { "<stdin>" } else { path }
        @stdio.stderr.text.write(
          "\{label}:\{line}:\{column}: formatting differs, run fmt\n",
        )
        @env.exit(1)
      }
      println("OK")
    }
    ["fields", path] =>
      println(
        ToJson::to_json(@textproto.fields(read_input(path))).stringify(indent=2),
      )
    ["get", path, field] =>
      @stdio.stdout.text.write(
        @textproto.get_scalar(read_input(path), field) + "\n",
      )
    ["set-many", path, patch] => {
      guard path != "-" || patch != "-" else {
        fail("set-many cannot read both FILE and PATCH.json from stdin")
      }
      let values = patch_values(read_input(patch))
      @stdio.stdout.text.write(@textproto.set_many(read_input(path), values))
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
  run(@env.args()[1:]) catch {
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}
