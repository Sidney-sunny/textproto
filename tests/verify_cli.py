"""Run the built MoonBit CLI against independent data and reference tools."""
from __future__ import annotations

from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "_build/wasm/debug/build/cmd/main/main.wasm"


def process(*args, cwd=ROOT, data=b"", fail=False):
    result = subprocess.run([str(arg) for arg in args], cwd=cwd, input=data,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            timeout=45, check=False)
    if (result.returncode == 0) == fail:
        raise AssertionError((args, result.returncode,
                              result.stderr.decode("utf-8", "replace")[:700],
                              result.stdout.decode("utf-8", "replace")[:350]))
    return result.stdout


def run(*args, **options):
    return process("moonrun", BINARY, "--", *args, **options).decode("utf-8")


if not BINARY.is_file():
    raise SystemExit("Run moon build --target wasm first.")


from google.protobuf import descriptor_pb2, text_format


def read_message(source):
    return text_format.Parse(source, descriptor_pb2.FileDescriptorProto())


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
    changed = run("set", path, "message_type.field.number", "17")
    assert changed == source.replace("number:1", "number:17")
    expected.message_type[0].field[0].number = 17
    assert read_message(changed) == expected
    path.write_bytes(fmt.encode())
    assert run("fmt", path) == fmt
    assert "OK" in run("check", path)
    assert run("set", path, "package", "a b:true", fail=True) == ""
    assert run("set", path, "missing", "1", fail=True) == ""
    path.write_bytes(b"message_type: {name: 'oops'")
    assert run("fmt", path, fail=True) == ""
print("PASS: the official Protobuf parser reads the original, txtpbfmt and our output identically.")
