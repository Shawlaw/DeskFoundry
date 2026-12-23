# desktop-update-publisher

[English README](./README.en.md)

这是 `desktop-updater` 的发布侧 CLI。它从一个已经构建好的 portable ZIP 计算 SHA-256 与精确大小，生成 `updates/stable.json`，并使用 Ed25519 私钥生成 detached Base64 签名文件 `updates/stable.json.sig`。

通过 `create --expected-public-key <Base64>` 可在写入清单前验证私钥推导出的公钥。共享 GitHub Action 会强制执行这一校验。

```powershell
# 仅在受控终端生成一次；私钥只能进入 GitHub Environment secret。
cargo run -p desktop-update-publisher -- keygen
```

完整参数、GitHub Action 和密钥管理要求见 [portable 更新规范](../../docs/portable-update-guide.md)。

## macOS 通用应用

`create --target macos-universal` 使用同一份 Schema 1 清单和 Ed25519 签名。ZIP 必须包含唯一的 `.app` 根目录，文件通过 `desktop-update.toml` 逐一声明。完整应用包将作为整体替换，因此 `preserve_files` 必须为空。例如：

```toml
app_id = "com.example.myapp"
channel = "stable"
archive_root = "MyApp.app"
replace_files = [
  "Contents/Info.plist",
  "Contents/MacOS/MyApp",
  "Contents/MacOS/MyAppUpdater",
  "Contents/_CodeSignature/CodeResources",
]
```

将实际发布包中的其他资源文件也加入 `replace_files`。路径必须为规范化的 ASCII 路径，禁止重复项、大小写冲突、符号链接、其他特殊文件和根目录之外的内容。发布器检查布局与解压大小，调用方负责构建并验证通用架构和应用签名。

共享 Action 支持 macOS runner。调用前安装稳定版本 Rust 并上传 ZIP，按既有参数传入 `target: macos-universal` 与 `archive_root` 所对应的 ZIP。Action 在产品仓库的默认分支发布清单及签名。
