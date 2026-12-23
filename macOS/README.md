# DeskFoundry macOS 更新助手

适用于 macOS 13 或更新版本的原生 Swift 5 应用，无第三方依赖。应用可直接 vendoring `DeskFoundryUpdater.swift`。

## 编译和接入

```sh
swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
  DeskFoundryUpdater.swift -o DeskFoundryUpdater
```

发布侧应提供经身份验证的更新清单，以及校验过哈希的应用压缩包。调用助手之前，宿主应校验清单的签名和版本、压缩包哈希，并在私有临时目录中安全解压，核对预期的应用包。助手再次检查当前包、候选包和待交换副本的 bundle identifier、版本和代码签名。对于 ad hoc 签名，来源认证依赖前述签名清单。

宿主应将助手复制到更新临时目录（应用包之外），启动以下命令，并等待 ready 文件包含本次 token，再将相同 token 原子写入 proceed 文件，然后正常退出。临时目录权限建议为 0700。每次更新生成新的 UUID token。

```sh
DeskFoundryUpdater install \
  --current-app /Applications/Example.app \
  --candidate-app /private/tmp/example-update/Example.app \
  --parent-pid 12345 \
  --bundle-id com.example.app \
  --version 2.0.0 \
  --token 0147EE3B-EAFD-4376-8D7C-AB308D15F9F3 \
  --ready-file /private/tmp/example-update/ready \
  --proceed-file /private/tmp/example-update/proceed
```

路径和 PID 应由宿主获取，版本为清单中预期版本。助手使用同卷原子交换，因此目标目录必须可写且文件系统必须支持交换操作。助手不请求提权。准备失败时，宿主保留运行状态，并删除 ready 文件或下载目录取消更新。成功交接时必须保留两个文件，助手在旧应用退出后再次确认 token 才会替换应用包。

新应用由 Launch Services 启动，接收两个参数：

```
--deskfoundry-update-ack /Applications/.Example.app.deskfoundry-update/startup-ack
--deskfoundry-update-token 0147EE3B-EAFD-4376-8D7C-AB308D15F9F3
```

应用正常初始化完成后，用 `Data(token.utf8).write(to: ackURL, options: .atomic)` 写入原样 token，且不附加换行。此文件位于应用安装目录下的专用私有事务目录。宿主仅接受符合本身安装路径的确认路径与 UUID，并且测试或只读检查模式不得确认。

助手等待旧应用退出最多 30 秒，原子交换应用包，再启动新应用并等待确认最多 30 秒。启动失败或未确认时，助手终止自己启动的候选应用，交换回旧应用并重启旧应用。退出状态 0 表示确认成功，1 表示失败（包括成功回退）。助手清理自己的事务目录和 token 匹配的 ready / proceed 文件，下载目录由宿主管理，可在助手退出之后清理。

如果助手异常中断、Launch Services 启动状态无法确定、应用无法退出或交换失败，助手保留事务文件用于恢复。此时先退出相关应用和助手，再检查同目录 `.<应用名称>.app.deskfoundry-update/` 内的应用版本，确认后手动恢复需要的版本。事务目录同时用于防止并行更新。

## 本地验证

在已登录图形会话的 macOS 中运行：

```sh
./test-updater.sh
```

没有图形登录会话时，脚本仅编译助手并跳过图形启动测试。测试构建临时签名应用，检查安装就绪通知、取消、未确认交接、更新启动确认、启动退出回退和未确认超时回退。测试仅操作临时目录中的应用。
