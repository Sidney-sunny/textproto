# MoonTextProto · 保留注释的 TextProto 格式化与编辑

维护 `.textproto`、`.pbtxt` 或 `.txtpb` 文件时，经常只想改第二台服务器的端口。MoonTextProto 能列出精确字段路径，读取或替换指定值，也支持在一次校验后同时应用多处修改。

## 运行示例

模块 `Sidney-sunny/textproto`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。安装 MoonBit 后，第一次使用可先克隆仓库。

```sh
git clone https://github.com/Sidney-sunny/textproto.git
cd textproto
```

在项目根目录运行以下命令。修改结果写到标准输出，示例文件保持原样。需要保存结果时，请重定向到新路径，避免 Shell 提前清空输入文件。

```sh
moon run cmd/main -- fmt examples/compact.pbtxt
moon run cmd/main -- check examples/service.textproto
moon run cmd/main -- set examples/service.textproto server.port 8443
moon run cmd/main -- set-string examples/service.textproto 'labels[1]' staging
moon run cmd/main -- fields examples/cluster.textproto
moon run cmd/main -- get examples/cluster.textproto 'server[1].port'
moon run cmd/main -- set-many examples/cluster.textproto examples/update.json
```

`check` 输出 `OK`。第三条只将 `8080` 改成 `8443`，同行的 `# public listener` 仍在。第四条把第二个标签替换为带引号的字符串。最后三条先列出可编辑路径，再读出 `8081`，最后将第二台服务器改为 `staging` 和 `9443`，并把第二个标签更新为 `qa`。

## 管道输入

在文件路径处写 `-`，命令就会从标准输入读取 UTF-8 文本。下面两条命令分别读取配置和补丁，都将第二台服务器的端口改为 `9443`。

```sh
moon run cmd/main -- set - 'server[1].port' 9443 < examples/cluster.textproto
printf '%s\n' '{"server[1].port":"9443"}' | moon run cmd/main -- set-many examples/cluster.textproto -
```

也可以把一次修改的结果直接交给下一条命令核对。下例输出 `9443`。

```sh
moon run cmd/main -- set-many examples/cluster.textproto examples/update.json |
  moon run cmd/main -- get - 'server[1].port'
```

`set-many` 的配置和补丁中只能有一个来自标准输入。文件名恰好是 `-` 时可写 `./-`。

## 在 CI 中检查格式

`moon run cmd/main -- check examples/compact.pbtxt` 会以非零状态退出，并在标准错误流中指出第一处差异。

```text
examples/compact.pbtxt:2:7: formatting differs, run fmt
```

这里的第 2 行第 7 列是 `server` 后缺少空格的位置。行、列从 1 开始，列按 Unicode 码点计数。检查管道输入时，路径显示为 `<stdin>`。换行符不同或文件末尾缺少换行也会触发提示。

## 行为与边界

- `fmt` 采用两格缩进和 LF 换行，保留字段顺序与注释内容，把尖括号消息统一为花括号。注释位置和换行可能随格式化调整。`check` 要求输入与本工具输出完全相同。
- `fields` 按文件顺序输出 `path`、原始字面量 `literal` 及从 1 开始的行号 `line`。`get` 输出原始字面量，字符串包含引号。单个字段直接用字段名，重复字段及显式列表从 0 编号。例如 `server[1].port` 指向第二个同名消息。如果同名字段又是列表，可用 `row[0][1].x` 区分出现次序和列表位置。
- `set` 接收一项 TextProto 标量，`set-string` 给普通文本加引号并转义。`set-many` 读取一个 JSON 对象，键为字段路径，值为包含 TextProto 字面量的 JSON 字符串。例如 `{"port":"443","enabled":"true"}`。字符串的写法见 [示例补丁](examples/update.json)。
- 定点修改保留原有换行与周边注释。相邻引号拼接出的字符串可作为一个值读取。替换多段标量时，内部注释会保留在新值前面。遇到路径缺失、下标歧义、JSON 重复键或无效替换，整次操作不输出修改结果。
- 内置语法解析器不加载 `.proto` 描述符，因此不检查字段是否存在于 schema、枚举范围或类型兼容性。接受常用消息、字符串、列表和扩展名，限制嵌套深度。
- 单独占一行的 `# txtpbfmt: disable` 会让 `fmt` 原样返回、`check` 通过并阻止定点修改。支持文件开头的 BOM，以及 LF、CRLF 和 CR 换行。字符串内或字段同行的这段文字不会触发禁用。

完整命令帮助可用 `moon run cmd/main -- help` 查看。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

用 `FileDescriptorProto` 对照 Google Protobuf 和 `txtpbfmt`，检查格式化前后的消息内容、重复字段定位、拼接字符串内的注释、批量改动、错误输入和 CRLF。脚本也验证管道输入、错误位置及失败时标准输出为空。需要 Python 3、`protobuf` 和 `txtpbfmt`。验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

要对照 Windows 原生可执行文件，可再运行以下两条命令。其他系统使用本机生成的可执行文件路径。

```powershell
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/main/main.exe
```

## 参考与许可

按 [Protobuf Text Format 规范](https://protobuf.dev/reference/protobuf/textformat-spec/) 实现。[txtpbfmt](https://github.com/protocolbuffers/txtpbfmt) 用于语义对照，两者的排版策略可以不同。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
