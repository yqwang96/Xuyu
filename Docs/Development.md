# 构建与验收须臾

[中文首页](../README.md) · [English](../README.en.md) · [使用指南](Guide.html) · [MIT](../LICENSE)

## 先跑一个独立副本

在 macOS 14 或更高版本上使用 Swift 6、Python 3 和命令行开发工具。编译 iPhone 应用需要完整 Xcode 和 iOS SDK。下列命令在仓库根目录执行，不会启动正式应用、改动个人计时或在手机上安装。

```sh
./Tools/swift.sh test
./Tools/mac.sh
python3 Tools/package.py
(cd dist && shasum -a 256 -c SHA256SUMS.txt)
```

- 核心测试使用内存示例与临时目录。附近同步测试会用临时配对信息启动本机网络端点，检查往返、去重和错误配对。受限环境可能禁止服务发现。
- Mac 脚本按本机架构构建，输出 `dist/须臾.app`、应用压缩包和内嵌 16 幅示例图的离线指南。应用使用本机签名，发布给其他人前应考虑 Developer ID 签名与 Apple 公证。
- 打包脚本检查应用签名、资源和工程配置，并生成 `dist/须臾-完整工程.zip`。源码包不需要已签名的快捷指令，不收录本地签名覆盖文件、个人记录或设备日志。

## iPhone、小组件和签名

```sh
./Tools/ios.sh simulator
./Tools/ios.sh device
```

前者编译模拟器 Debug 版，后者编译真机架构 Release 版。两者都关闭了代码签名，不会自动安装。Xcode 不在默认路径时，可以通过 `DEVELOPER_DIR` 指定其 Developer 目录。

真机首次运行前执行以下命令，然后在本机填写两个值。已有本地配置时保留原文件。

```sh
cp -n Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
open Xuyu.xcodeproj
```

`XUYU_BUNDLE` 是主应用唯一标识，扩展自动加上 `.quick` 后缀。`DEVELOPMENT_TEAM` 是你的 Apple 开发团队编号。不要把这两个本地值填写在公共模板中。使用 Xcode 为两个目标选择相同团队。Xcode 也可能把手动签名选择保存到工程文件，提交前请检查差异。

[安装助手](../Tools/phone.py)默认只检查真机连接和签名条件。加 `--build-only` 时通过 Xcode 构建并验证签名。加 `--install` 或双击 [安装到iPhone.command](../安装到iPhone.command) 会尝试为唯一连接且受信任的手机构建、签名、安装和启动。Xcode 可能与 Apple 交互以更新签名资料。安装助手不在后台自动续签。

**已有记录时**，先在「设备 → 文件传递与备份」导出 JSON，保存在私人目录。保留原工程、团队、应用标识与手机上现有的应用。更换标识可能得到独立的数据容器。请勿将真实账本放入仓库。

## 快捷指令是可选项

使用 Mac 和 iPhone 原生版不需要快捷指令。在 Mac 上运行以下命令，可以在 `.build/shortcuts` 查看 16 个空白动作模板。

```sh
python3 Tools/shortcuts.py
```

仅在愿意让系统将模板提交给 Apple 校验签名时运行 `python3 Tools/shortcuts.py --sign`。签名结果保存在 `dist/快捷指令`。再次运行 `./Tools/mac.sh` 会将已有指令复制到本地 Mac 应用。请把签名文件留在本机。手机先运行「须臾·联通测试」，再核对 Mac「设备」中的时间。测试信号不计入活动。

## 记录如何合并

- [原始记录和去重](../Sources/TimeCore/Journal.swift)按记录编号校验并合并。遇到标识相同而内容冲突的记录会报错。
- [活动时间线](../Sources/TimeCore/ActivityTimeline.swift)和[设备时间线](../Sources/TimeCore/DeviceTimeline.swift)处理独立的离线切换。较晚开始的活动截断前一段，较早的活动不会自行恢复。对已经看到的时段做修订会保留编辑时的上下文。
- [统计分析](../Sources/TimeCore/TimeAnalysis.swift)按当地日历汇总。测试覆盖跨夜、夏令时、短时段、补记和撤销。
- [本地网络](../Sources/TimeCore/Nearby.swift)与[云盘交换](../Sources/TimeCore/DriveExchange.swift)负责传递记录。iCloud 云盘的本机文件读写时间不能证明对端已收到数据。

## 怎样确认跨设备接力有效

用专用测试数据分别做两次。先在 Mac 开始活动，在手机离线切换，重新连接后核对两端的开始时间与时长。再交换两台设备的角色。最后再次同步，确认总时长没有翻倍。使用自己的设备时，可直接对照日常真实切换，无需制造额外记录。

可选的界面测试需要一台专用且已启动的 iOS 模拟器。把它的设备标识设为环境变量 `SIM_UDID`。这些脚本会安装测试应用并操作模拟器。

```sh
./Tools/verify-analytics.sh "$SIM_UDID"
./Tools/verify-handoff.sh "$SIM_UDID"
./Tools/verify-location.sh "$SIM_UDID"
```

定位脚本会改变该模拟器的位置并在退出时清理。模拟行程只检查程序响应，不代表真实通勤的定位精度。

新增源文件后，可用 `python3 Tools/project.py` 重新生成工程和部分配置。它会覆盖工程文件，请先保存自定义设置。提交前只附最小复现步骤、系统版本和模拟数据。请勿分享真实地名、账本、配对二维码、描述文件或个人签名配置。
