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
fn input_label(path : String) -> String {
  if path == "-" {
    "<stdin>"
  } else {
    path
  }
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
      if @textproto.check(read_input(path)) is Some({ line, column, }) {
        @stdio.stderr.text.write(
          "\{input_label(path)}:\{line}:\{column}: formatting differs, run fmt\n",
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
  let args = @env.args()[1:]
  run(args) catch {
    @textproto.SyntaxError(pos, message) => {
      @stdio.stderr.text.write(
        "\{input_label(args[1])}:\{pos.line}:\{pos.column}: \{message}\n",
      )
      @env.exit(1)
    }
    err => {
      @stdio.stderr.text.write("\{err}\n")
      @env.exit(1)
    }
  }
}
