# MoonTextProto · 保留注释的 TextProto 格式化与编辑

维护 `.textproto`、`.pbtxt` 或 `.txtpb` 文件时，怎样只改第二台服务器的端口，同时保留原有注释和排版？MoonTextProto 可以按路径读写字段，也能从两份配置生成补丁。应用前可以预览改动，发现旧值已变时整批停止。

## 在 MoonBit 项目中使用

在使用方的模块根目录添加 [Sidney-sunny/textproto](https://mooncakes.io/docs/Sidney-sunny/textproto)。以下示例使用 `0.2.0`。

```sh
moon add Sidney-sunny/textproto
```

下面的例子只在测试中调用库。在调用方的 `moon.pkg` 中加入测试依赖。若要在常规 `.mbt` 文件里使用，去掉 `for "test"`。

```mbt
import {
  "Sidney-sunny/textproto",
} for "test"
```

将下面的测试保存为 `config_test.mbt`，运行 `moon test`。目标配置只提供新值，输出仍保留原文件的注释和 CRLF 换行。

```mbt
test "update the second server" {
  let source = "server{port:8080} server{port:8081} # staging only\r\n"
  let doc = @textproto.parse(source)
  let target = @textproto.parse("server { port: 8080 } server { port: 9443 }")
  let patch = doc.diff(target).unwrap()
  let result = doc.apply_patch(patch)
  assert_eq(result.changes.length(), 1)
  assert_eq(result.changes[0].path, "server[1].port")
  assert_eq(result.output, "server{port:8080} server{port:9443} # staging only\r\n")
  assert_true(@textproto.parse(result.output).diff(target) is None)
  assert_eq(doc.get_scalar("server[1].port"), "8081")
}
```

- `doc.fields()` 按源文件顺序列出所有可编辑路径。每次编辑都从原文开始。要接着修改新值，用 `@textproto.parse(result.output)` 建立新索引。
- `doc.diff(target)` 和 `@textproto.diff(source, target_text)` 在没有标量差异时返回 `None`。示例中的输入已知有差异，所以直接用 `unwrap()`。一般情况应分别处理 `Some(patch)` 和 `None`。
- `ToJson::to_json(patch).stringify()` 可保存补丁。`@textproto.Patch::parse(json)` 读取补丁，`@textproto.apply_patch(source, json)` 可一步完成读取和应用。条件不符会抛出 `PatchConflict(path, line)`。
- 旧接口 `@textproto.parse_patch(json)` 只接受路径到字面量字符串的映射，可直接交给 `doc.set_many(...)`。手工构造映射可用 `@textproto.quote_string("qa")` 生成带引号的字面量。
- `@textproto.check(source)` 返回首处格式差异的 `Some(Position)`，格式合规时返回 `None`。TextProto 语法错误会抛出 `SyntaxError(position, message)`。路径缺失、禁用编辑、补丁和替换值错误可按 [EditError 的各个构造器](pkg.generated.mbti) 处理。

## 运行命令行工具

用 MoonBit 1.0.0-rc1 验证了 Wasm、Windows 原生、Wasm GC 和 JavaScript 四个后端的库接口。命令行工具支持 Wasm 与原生后端。安装 MoonBit 后，克隆仓库即可运行示例。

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

`check` 输出 `OK`。第三条只将 `8080` 改成 `8443`，同行的 `# public listener` 仍在。第四条把第二个标签替换为带引号的字符串。

最后三条命令使用同一份[集群配置](examples/cluster.textproto)。`fields` 列出六个标量，其中 `server[1].port` 位于第 8 行，`get` 读出 `8081`。应用[补丁](examples/update.json)后，输出中的三处变动如下。

```diff
-  host: "canary"  # staging only
-  port: 8081
+  host: "staging"  # staging only
+  port: 9443
 }
-labels: ["local", "dev"]
+labels: ["local", "qa"]
```

第一台服务器仍为 `gateway:8080`，原文件保持不变。

## 生成补丁、预览和核对旧值

从[集群配置](examples/cluster.textproto)和[目标配置](examples/staging.textproto)生成补丁，再检查它会修改哪些行。下面三条命令使用同一份补丁，最后一条把完整配置写到新文件。

```sh
moon run cmd/main -- diff examples/cluster.textproto examples/staging.textproto > changes.json
moon run cmd/main -- preview examples/cluster.textproto changes.json
moon run cmd/main -- set-many examples/cluster.textproto changes.json > updated.textproto
```

`preview` 按源文件顺序返回 JSON 数组。示例中第 7、8、10 行有变化，其中端口对应的记录如下。

```json
{"path":"server[1].port","line":8,"before":"8081","after":"9443"}
```

`diff` 只为有变化的路径生成旧值条件。重复字段按位置匹配。如果还需要确认第一台服务器的身份，可像[手写补丁](examples/guarded.json)这样添加一项只读条件。

```json
{
  "server[0].host": { "expect": "\"gateway\"" },
  "server[1].host": { "expect": "\"canary\"", "string": "staging" },
  "server[1].port": { "expect": "8081", "value": "9443" },
  "labels[1]": { "expect": "\"dev\"", "string": "qa" }
}
```

- `expect` 精确匹配 `get` 读出的原始字面量，包括引号和多段标量内部的空白、注释。只写 `expect` 时，该字段参与校验且保持原样。
- `value` 接受一个 TextProto 标量的写法。`string` 接受普通文本并自动加引号、转义。两者不能同时出现。每个选项都使用 JSON 字符串。
- `preview` 和 `set-many` 都会先核对所有条件。任何条件失败都会以非零状态退出，标准输出为空。冲突诊断给出路径和原始行号，省略配置值。补丁和预览中包含配置值，写入日志前请留意敏感内容。
- `diff` 要求字段名、顺序、消息层次和列表长度一致。它忽略注释和排版，区分 `01` 和 `1`、单引号和双引号。没有差异时输出 `{}`，此时脚本应跳过后两步。为防止误用空补丁，`preview` 和 `set-many` 仍拒绝 `{}`。非空补丁只有校验项或没有实际变更时，预览为 `[]`。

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

`set-many`、`preview` 和 `diff` 每次只能有一个文件来自标准输入。文件名恰好是 `-` 时可写 `./-`。

## 在 CI 中检查格式

`moon run cmd/main -- check examples/compact.pbtxt` 会以非零状态退出，并在标准错误流中指出第一处差异。

```text
examples/compact.pbtxt:2:7: formatting differs, run fmt
```

这里的第 2 行第 7 列是 `server` 后缺少空格的位置。行、列从 1 开始，列按 Unicode 码点计数。检查管道输入时，路径显示为 `<stdin>`。换行符不同或文件末尾缺少换行也会触发提示。

可以把多个路径交给一次 `check`。下面的命令会检查两个文件，只报告第二个文件的问题。

```sh
moon run cmd/main -- check examples/service.textproto examples/compact.pbtxt
```

每个文件最多报告一个问题。遇到文件读取失败、语法错误或格式不符，工具会继续检查后续文件，按参数顺序将诊断写到标准错误流，最终以状态码 `1` 退出，标准输出为空。全部通过时只输出一次 `OK`。参数中最多可有一个 `-`。

## 行为与边界

- `fmt` 采用两格缩进和 LF 换行，保留字段顺序与注释内容，把尖括号消息统一为花括号。注释位置和换行可能随格式化调整。`check` 要求输入与本工具输出完全相同。
- `fields` 按文件顺序输出 `path`、原始字面量 `literal` 及从 1 开始的行号 `line`。`get` 输出原始字面量，字符串包含引号。单个字段直接用字段名，重复字段及显式列表从 0 编号。例如 `server[1].port` 指向第二个同名消息。如果同名字段又是列表，可用 `row[0][1].x` 区分出现次序和列表位置。
- `set` 接收一项 TextProto 标量，`set-string` 给普通文本加引号并转义。`set-many` 和 `preview` 也兼容[旧版补丁](examples/update.json)，如 `{"port":"443","enabled":"true"}`。同一份补丁可以混用字面量和条件对象。
- 定点修改保留原有换行与周边注释。相邻引号拼接出的字符串可作为一个值读取。替换多段标量时，内部注释通常移到新值前面。若这会使同行的禁用标记独占一行，工具会尝试把新值放在标记前，无法保持标记无效时拒绝整次操作。路径缺失、下标歧义、JSON 重复键或无效替换也会导致整次操作失败，标准输出为空。
- 扩展名和展开的 `Any` 类型名保留方括号。例如 `[pkg.key]` 和 `detail.[type.googleapis.com/google.protobuf.Int32Value].value`。名称内的空白与注释不参与路径匹配，定点修改仍保留它们。
- 内置语法解析器不加载 `.proto` 描述符，因此不检查字段是否存在于 schema、枚举范围或类型兼容性。嵌套深度有限制。前导零整数按八进制解析，`09`、`01.2`、超出单字节范围的八进制转义和无效 Unicode 码点会被拒绝。十六进制字节转义使用小写 `x`，如 `\x41`。从 `0.1.1` 起拒绝 `\X41`。
- 单独占一行的 `# txtpbfmt: disable` 会让 `fmt` 原样返回、`check` 通过并阻止定点修改。支持文件开头的 BOM，以及 LF、CRLF 和 CR 换行。字符串内或字段同行的这段文字不会触发禁用。

用 `moon run cmd/main -- --version` 查看版本，`moon run cmd/main -- help` 查看完整命令帮助。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

[GitHub Actions](https://github.com/Sidney-sunny/textproto/actions/workflows/verify.yml) 在推送到 `main` 和提交拉取请求时运行四个后端的库测试，并验证 Wasm 与 Windows 原生命令行。紧凑示例故意保留排版错误。测试先确认 `check` 在第 2 行第 7 列失败，再把 `fmt` 的输出交给 `check`，确认返回 `OK`。

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

测试脚本为仓库示例构造仅用于验证的消息描述符，让 Google Protobuf 分别读取原文、`fmt` 输出和 `txtpbfmt` 输出，比较字段值、列表和顺序。脚本还对照 `FileDescriptorProto`，解包编辑后的 `Any`，检查 1,088 种注释布局、重复字段定位、补丁生成与预览、旧值冲突、管道输入、CRLF、多文件诊断和失败时的空输出。

运行脚本需要 Python 3、`protobuf` 和 PATH 中的 `txtpbfmt`。日常使用无需安装这些测试工具。装有原生编译器和 Node.js 时，可用 `moon test --target all --deny-warn` 验证四个后端。

要对照 Windows 原生可执行文件，可再运行以下两条命令。其他系统使用本机生成的可执行文件路径。

```powershell
moon build --target native --release --deny-warn
python tests/verify_cli.py --binary ./_build/native/release/build/cmd/main/main.exe
```

## 参考与许可

按 [Protobuf Text Format 规范](https://protobuf.dev/reference/protobuf/textformat-spec/) 实现。[txtpbfmt](https://github.com/protocolbuffers/txtpbfmt) 用于语义对照，两者的排版策略可以不同。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
