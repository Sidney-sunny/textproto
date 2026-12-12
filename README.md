# MoonTextProto · 保留注释的 TextProto 格式化与编辑

维护 `.textproto`、`.pbtxt`、`.txtpb` 配置时，常常只想改一个端口或一项标签。MoonTextProto 可以格式化整份文件，也可以只替换目标标量，保留周围的注释、换行和引号。

## 运行示例

模块 `Sidney-sunny/textproto`。已用 MoonBit 1.0.0-rc1 验证 Wasm 与 Windows 原生后端。在项目根目录运行以下命令。

```sh
moon run cmd/main -- fmt examples/compact.pbtxt
moon run cmd/main -- check examples/service.textproto
moon run cmd/main -- set examples/service.textproto server.port 8443
moon run cmd/main -- set-string examples/service.textproto 'labels[1]' staging
```

`check` 输出 `OK`。第三条只将 `8080` 改成 `8443`，同行的 `# public listener` 仍在。第四条把第二个标签替换为带引号的字符串。结果写到标准输出，示例文件保持原样。

## 行为与边界

- `fmt` 采用两格缩进和 LF 换行，保留字段顺序与注释内容，把尖括号消息统一为花括号。注释位置和换行可能随格式化调整。`check` 要求输入与本工具输出完全相同。
- `set` 接受一项 TextProto 标量，`set-string` 负责字符串转义。路径支持点分隔字段名和从 0 开始的显式列表下标。路径不存在、重复字段无法唯一定位或尝试插入其他字段时会报错。
- 内置语法解析器不加载 `.proto` 描述符，因此不检查字段是否存在于 schema、枚举范围或类型兼容性。接受常用消息、字符串、列表和扩展名，限制嵌套深度。遇到单行 `# txtpbfmt: disable` 指令时保留原文并拒绝定点修改。

完整命令帮助可用 `moon run cmd/main -- --help` 查看。无效参数或输入返回非零退出码，错误写入标准错误流。

## 如何验证

```sh
moon check --deny-warn
moon test --deny-warn
moon build --target wasm --deny-warn
python tests/verify_cli.py
```

验证脚本将 `FileDescriptorProto` 文本分别交给本工具和 `txtpbfmt`，再由 Google Protobuf 解析并比较消息内容。它还检查二次格式化不再改变结果、单字段修改和无效输入。需要 Python 3、`protobuf` 包和 `txtpbfmt`。 验证脚本仅用于测试，日常使用无需 Python。原生环境可另跑 `moon test --target native --deny-warn`。

## 参考与许可

按 [Protobuf Text Format 规范](https://protobuf.dev/reference/protobuf/textformat-spec/) 实现。[txtpbfmt](https://github.com/protocolbuffers/txtpbfmt) 用于语义对照，两者的排版策略可以不同。

主要逻辑由 MoonBit 实现，示例数据随仓库提供。项目采用 [Apache-2.0](LICENSE)。
