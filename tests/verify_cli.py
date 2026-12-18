"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

import argparse
from pathlib import Path
import json
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
arguments = argparse.ArgumentParser(description=__doc__)
arguments.add_argument("--binary", type=Path, help="test this native executable instead of the Wasm build")
options = arguments.parse_args()
if options.binary:
    BINARY = options.binary.resolve()
    CLI = [BINARY]
else:
    BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"
    CLI = ["moonrun", BINARY, "--"]


def process(*args, cwd=ROOT, data=b"", fail=False, diagnostic=None):
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    if (result.returncode != (1 if fail else 0)
            or (fail and (result.stdout or not result.stderr))
            or (diagnostic and diagnostic.encode() not in result.stderr)):
        raise AssertionError((args, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    return result.stdout


def run(*args, **options):
    return process(*CLI, *args, **options).decode("utf-8")


if not BINARY.is_file():
    raise SystemExit(f"Build the selected CLI first. Missing file {BINARY}")


from google.protobuf import descriptor_pb2, text_format


def read_message(source):
    return text_format.Parse(source, descriptor_pb2.FileDescriptorProto())


def verify_stdin():
    source = ("dependency: ['a' # first\n, # next\n'b'] # list\n"
              "; # end\nname:'b'\n").encode()
    formatted = run("fmt", "-", data=source)
    assert read_message(formatted) == read_message(source.decode())
    assert formatted.splitlines() == [
        "dependency: [", "  'a',  # first", "  # next", "  'b'",
        "]  # list", "# end", "name: 'b'",
    ]
    assert run("check", "-", data=formatted.encode()).strip() == "OK"
    run("check", "-", data="name: '🗺' # a\n".encode(), fail=True,
        diagnostic="<stdin>:1:11: formatting differs")
    assert run("fmt", "-", data=b"") == ""
    for protected in ["\ufeff# txtpbfmt: disable\r\nname:'x'", "name:'x'\r# txtpbfmt: disable\r"]:
        assert run("fmt", "-", data=protected.encode()) == protected
        run("set-string", "-", "name", "y", data=protected.encode(),
            fail=True, diagnostic="disable directive")

    # Read across buffer boundaries without normalizing CRLF or splitting UTF-8.
    long_text = "# 📝中文\r\n" * 7000 + "name:'a'\r\n"
    data = long_text.encode()
    assert run("get", "-", "name", data=data) == "'a'\n"
    assert json.loads(run("fields", "-", data=data)) == [
        dict(path="name", literal="'a'", line=7001)
    ]
    assert run("set", "-", "name", "'b'", data=data) == long_text.replace("'a'", "'b'")
    assert run("set-string", "-", "name", "-", data=data) == long_text.replace("'a'", '"-"')


verify_stdin()
source = """# descriptor fixture
name:'demo.proto' package:"example"
message_type:<name:"Entry" field:{name:"count" number:1 type:TYPE_INT32}> # field
dependency:["one.proto","two.proto"]
syntax:"proto3"
"""
with tempfile.TemporaryDirectory(prefix="textproto-") as temp:
    path = Path(temp) / "original.textproto"
    path.write_bytes(source.encode())
    expected = read_message(source)
    upstream = process("txtpbfmt", data=source.encode()).decode()
    assert read_message(upstream) == expected
    fmt = run("fmt", path)
    assert read_message(fmt) == expected
    assert "# field" in fmt and "# descriptor fixture" in fmt
    run("check", path, fail=True, diagnostic=f"{path}:2:6: formatting differs")
    changed = run("set", path, "message_type.field.number", "17")
    assert changed == source.replace("number:1", "number:17")
    expected.message_type[0].field[0].number = 17
    assert read_message(changed) == expected
    path.write_bytes(fmt.encode())
    assert run("fmt", path) == fmt
    assert "OK" in run("check", path)
    assert run("set", path, "package", "a b:true", fail=True) == ""
    assert run("set", path, "missing", "1", fail=True) == ""
    source = """# 🔧 keep this comment
name: "app.proto" dependency: "a.proto" dependency: "b.proto"
message_type { name:"A" field { name:"foo" number:1 type:TYPE_INT32 } }
message_type { name:"B"
 field { name:"name" number:1 type:TYPE_STRING }
 field { name:"id" number:2 type:TYPE_INT64 } # 留下注释
}
""".replace("\n", "\r\n")
    path.write_bytes(source.encode())
    expected = read_message(source)
    target = "message_type[1].field[1].number"
    rows = json.loads(run("fields", path))
    assert len({row["path"] for row in rows}) == len(rows) == 14
    assert next(row for row in rows if row["path"] == target) == dict(path=target, literal="2", line=6)
    assert run("get", path, target).strip() == "2"
    assert run("get", path, "dependency", fail=True) == ""
    assert run("set", path, "message_type.field.name", "bad", fail=True) == ""
    patch = path.with_suffix(".json")
    patch.write_text(json.dumps({target: "7", "dependency[0]": '"other.proto"'}), encoding="utf-8")
    updated = run("set-many", path, patch)
    assert updated == source.replace("number:2", "number:7").replace('"a.proto"', '"other.proto"')
    assert run("set-many", "-", patch, data=source.encode()) == updated
    assert run("set-many", path, "-", data=patch.read_bytes()) == updated
    run("set-many", "-", "-", fail=True, diagnostic="cannot read both")
    run("set-many", path, "-", data=b'{"name":"1","name":"2"}', fail=True)
    expected.message_type[1].field[1].number = 7
    expected.dependency[0] = "other.proto"
    assert read_message(updated) == expected
    assert read_message(process("txtpbfmt", data=updated.encode()).decode()) == expected
    for bad in ['{"name":"1","name":"2"}', '{}', '{"name":false}', '[]',
                '{"name":"1","dependency[3]":"5"}', '{"name":"1 extra:true"}']:
        patch.write_text(bad, encoding="utf-8")
        assert run("set-many", path, patch, fail=True) == ""
    assert path.read_bytes() == source.encode()
    joined = 'name: "ex" # join\r\n  "ample.proto"  # keep\r\n'
    path.write_bytes(joined.encode())
    parsed = read_message(joined)
    assert parsed.name == "example.proto"
    assert read_message(run("fmt",path)) == read_message(process("txtpbfmt",data=joined.encode()).decode()) == parsed
    assert run("get",path,"name") == '"ex" # join\r\n  "ample.proto"\n'
    replaced = run("set-string",path,"name","updated.proto")
    assert "# join\r\n" in replaced and "# keep\r\n" in replaced
    assert read_message(replaced).name == "updated.proto"
    assert run("set",path,"name", '"a" # extra\n "b"', fail=True) == ""
    path.write_bytes(b"message_type: {name: 'oops'")
    assert run("fmt", path, fail=True) == ""
print("PASS: the official Protobuf parser reads the original, txtpbfmt and our output identically.")
