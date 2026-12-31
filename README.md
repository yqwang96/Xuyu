<p align="center">
  <img src="Docs/icon.png" width="96" alt="须臾时钟图标">
</p>

<h1 align="center">须臾 · Xuyu</h1>

<p align="center">在 Mac 上开始工作，合上电脑，在 iPhone 上继续记录。</p>
<p align="center">macOS 14+ · iOS 17+ · SwiftUI · <a href="README.en.md">English</a> · <a href="LICENSE">MIT</a></p>

<p align="center">
  <img src="Docs/Images/panel-focus.png" width="44%" alt="Mac 菜单栏里切换活动和查看今日累计">
  <img src="Docs/Images/analytics-week.png" width="25%" alt="iPhone 统计工作与通勤用时">
  <img src="Docs/Images/iphone-review.png" width="25%" alt="核对通勤建议和空白时段">
</p>

须臾用一条时间线记录工作、通勤、生活、用餐、学习、运动、娱乐和睡眠。点一下活动，上段结束，新的一段开始。周末可以回看每天的时间分布，也可以单独看一周花了多久工作、多久在路上。

- **随手记录**　Mac 菜单栏默认只显示图标和已用时长。iPhone 可以从主屏幕小组件和锁屏通勤入口开始记录。
- **忘了也能补**　点时间线上的空白时段，用滚轮调整时分。日期单独选，跨午夜会显示「次日」。
- **通勤自己确认**　可选用 iPhone 上的家和公司到离事件生成建议。确认后才计入统计，途中办事也能单独划出。
- **回看时间**　按日、周、月、年查看分类、规律和标签，支持导出 CSV 与 JSON 备份。文中配图使用示例数据。

<p align="center"><img src="Docs/Images/week.png" width="645" alt="Mac 周统计显示每天的工作和通勤、时间分布及标签"></p>

## 从源码开始

先在 Mac 上准备 Swift 6 工具链。Mac 版可用 Command Line Tools 构建，编译 iPhone 应用和小组件需要完整 Xcode。工程没有第三方包依赖。

```sh
git clone https://github.com/yqwang96/Xuyu.git
cd Xuyu
./Tools/mac.sh
open "dist/须臾.app"
```

点击菜单栏时钟，选择第一项活动。右键打开时间线。还没有记录时，可以在统计页点「查看示例统计」，示例只保存在内存中。想长期使用，退出后把应用拖进「应用程序」。脚本在本机签名，生成的应用未经 Apple 公证。

**同步与隐私**　记录先写入本机。如果 Mac 已有 iCloud 云盘的「快捷指令」目录，首次运行可能会自动尝试读写其中的 `Xuyu` 文件夹。只想用本机时，请在记录前到「设备 → iCloud 云盘」暂停同步。若已有须臾数据，请先备份，避免同时运行两份 Mac 应用。

### 安装到自己的 iPhone

1. 先运行 `open Xuyu.xcodeproj`，选择 **Xuyu** 方案和 iPhone 模拟器，按 **⌘R** 即可体验。
2. 安装到真机时，把 [签名示例](Config/Signing.local.xcconfig.example) 复制为 `Config/Signing.local.xcconfig`。将 `XUYU_BUNDLE` 改成自己的唯一应用标识，填写 `DEVELOPMENT_TEAM`。该文件已被 Git 忽略。
3. 在 Xcode 使用自己的 Apple 账号，确认 **Xuyu** 与 **XuyuQuick** 选择相同团队。连接、解锁并信任 iPhone，选择这部手机，按 **⌘R**。小组件会随主应用一起构建。

首次安装和后续续签请保持同一套标识。已有个人版本的用户请保留原工程与签名配置，示例标识无法直接接续原应用的数据。

## 两台设备怎样接力

| 方式 | 连接方法 | 怎样验证 |
| --- | --- | --- |
| 附近同步 | 两端连接同一可信局域网，允许本地网络访问。在 Mac「设备」开启配对，用 iPhone 扫码。 | Mac 保持运行，打开手机端，对照两端新活动的名称与开始时间。 |
| iCloud 云盘 | 同一 Apple 账号，两端选择「iCloud 云盘 → 快捷指令 → Xuyu」。 | 等另一端收到记录。单机打开过文件夹不代表上传完成。 |
| 手动传递 | 从设备页导出 JSON，使用隔空投送或文件传递，再在另一端预览并导入。 | 核对新增记录数。重复导入同一备份不会重复计时。 |

举个例子，09:00 在 Mac 开始工作，合盖后 18:05 在 iPhone 切换到通勤，18:50 到家切换到生活。即使 20:00 才打开电脑，同步完成后，工作仍在 18:05 结束，通勤是 45 分钟。

**离线冲突**按活动开始时间处理。两端独立补记的时段重叠时，较晚开始的活动会截断前一段。后面没有新记录时，旧活动不会自行恢复。主动编辑已经看到的时段则按选定范围修订。

**误触与跨天**会一起处理。已结束且不足 5 分钟的活动并入紧邻的上一段，包括补记和核对结果。第一段、暂停后没有紧邻前项的活动、恰好 5 分钟的活动都保留。先判断完整时长，再按当地零点拆分统计。原始切换记录仍可查看。

<details>
<summary>查看跨设备记录、调节时间和日期的示例</summary>

<p align="center">
  <img src="Docs/Images/iphone-handoff.png" width="30%" alt="按较晚的开始时间截断前段">
  <img src="Docs/Images/iphone-clock.png" width="30%" alt="独立的小时、分钟滚轮">
  <img src="Docs/Images/iphone-clock-date.png" width="30%" alt="跨天补记时只调整结束日期">
</p>

</details>

## 数据留在哪里

Mac 账本在 `~/Library/Application Support/Xuyu/journal-v1.json`，iPhone 账本保存在应用沙盒中。家和公司坐标仅存于手机的私有目录。同步记录可包含到离事件名称、时间、活动、备注与修订，不包含地点坐标。配对密钥保存在系统钥匙串。

本地账本、JSON 备份和 CSV 导出可能包含敏感日程。请勿把它们、个人定位、配对二维码、签名配置或真实设备日志发到公开 Issue。

## 更多说明

- [开发、测试、备份和可选的快捷指令](Docs/Development.md)
- [离线使用指南源码](Docs/Guide.html)  ·  构建后双击 `dist/须臾使用指南.html`，可离线查看全部图示。
- [MIT 许可证](LICENSE)  ·  允许修改、分发和商用，复制或分发时请保留版权声明及许可文本。
