///|
let usage =
  #|MoonTextProto — edit a Text Format file on stdout
  #|  fmt FILE                          Format with two-space indentation
  #|  check FILE                        Require canonical formatting
  #|  set FILE PATH SCALAR              Use a TextProto scalar, e.g. server.port 8443
  #|  set-string FILE PATH TEXT         Quote TEXT as a string
  #|PATH supports dotted names and list indices such as endpoints[1].port.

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
