///|
let usage =
  #|MoonTextProto — edit a Text Format file on stdout
  #|  fmt FILE                          Format with two-space indentation
  #|  check FILE                        Require canonical formatting
  #|  fields FILE                       List scalar paths, literals and lines as JSON
  #|  get FILE PATH                     Print the original literal for one path
  #|  set-many FILE PATCH.json          Apply a JSON object of path to literal string
  #|  set FILE PATH SCALAR              Use a TextProto scalar, e.g. server.port 8443
  #|  set-string FILE PATH TEXT         Quote TEXT as a string
  #|PATH uses zero-based occurrence and list indices, e.g. endpoints[1].port.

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
      @stdio.stdout.text.write(@textproto.format(@fs.read_text(path)))
    ["check", path] => {
      let source = @fs.read_text(path)
      guard @textproto.format(source) == source else {
        fail("\{path}: run fmt to format this file")
      }
      println("OK")
    }
    ["fields", path] =>
      println(
        ToJson::to_json(@textproto.fields(@fs.read_text(path))).stringify(
          indent=2,
        ),
      )
    ["get", path, field] =>
      @stdio.stdout.text.write(
        @textproto.get_scalar(@fs.read_text(path), field) + "\n",
      )
    ["set-many", path, patch] => {
      let values = patch_values(@fs.read_text(patch))
      @stdio.stdout.text.write(@textproto.set_many(@fs.read_text(path), values))
    }
    ["set", path, field, value] =>
      @stdio.stdout.text.write(
        @textproto.set_scalar(@fs.read_text(path), field, value),
      )
    ["set-string", path, field, value] =>
      @stdio.stdout.text.write(
        @textproto.set_string(@fs.read_text(path), field, value),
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
