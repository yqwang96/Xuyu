<p align="center">
  <img src="Docs/icon.png" width="96" alt="Xuyu clock icon">
</p>

<h1 align="center">Xuyu · 须臾</h1>

<p align="center">Start work on your Mac. Close the lid and track your commute on your iPhone.</p>
<p align="center">macOS 14+ · iOS 17+ · SwiftUI · <a href="README.md">简体中文</a> · <a href="LICENSE">MIT</a></p>

<p align="center">
  <img src="Docs/Images/panel-focus.png" width="44%" alt="Mac menu bar controls">
  <img src="Docs/Images/analytics-week.png" width="25%" alt="Weekly work and commute chart">
  <img src="Docs/Images/iphone-review.png" width="25%" alt="Review a suggested commute">
</p>

Xuyu is a personal time tracker for macOS and iOS. Start a new activity to end the previous one. Review a day, week, month or year by category and tag. The interface is in Simplified Chinese. Screenshots show sample data.

- Switch activities from the Mac menu bar, the iPhone app, a Home Screen widget or the commute shortcut on the Lock Screen.
- Fill gaps with separate time wheels and date controls. Overnight sessions count toward both days.
- Optionally set home and work on your iPhone. Arrival and departure events can suggest commutes for you to review. Suggestions only count after confirmation.
- Use CSV for analysis and JSON for importing or backing up records.

## Build for Mac

Use a Swift 6 toolchain from Xcode or Command Line Tools. The Swift package has no third-party dependencies.

```sh
git clone https://github.com/yqwang96/Xuyu.git
cd Xuyu
./Tools/mac.sh
open "dist/须臾.app"
```

Click the menu bar clock to start an activity or right-click for the timeline. The script signs the app locally with an ad hoc signature. This build is not notarized.

**Check sync before recording.** If the iCloud Drive Shortcuts folder exists, the Mac app can try to use its Xuyu subfolder on first launch. To keep new records local, pause iCloud Drive sync in 设备 (Devices) before starting. Back up existing data before changing builds.

## Build for iPhone

Open `Xuyu.xcodeproj` in Xcode. Run the **Xuyu** scheme on a simulator to try it without device signing. For your own phone, copy [the configuration example](Config/Signing.local.xcconfig.example) to `Config/Signing.local.xcconfig` and enter a unique bundle ID and your signing team. Use the same team for **Xuyu** and **XuyuQuick**. Connect and trust your iPhone, select it as the run destination and press **⌘R**. Keep the original team and identifiers for updates.

## How syncing works

Both devices save locally and can record while offline. On a trusted local network, open 设备 on your Mac, enable 附近同步 (Nearby Sync) and scan the pairing code in the iPhone app. Alternatively, select the same `iCloud Drive/Shortcuts/Xuyu` directory on both devices or exchange a JSON backup manually. Check that both devices show the new activity and its start time.

If work starts on your Mac at 09:00, your iPhone switches to commuting at 18:05 and personal time at 18:50, a sync at 20:00 still shows 45 minutes of commuting. Independent overlapping intervals are cut at the later start time. Reopening a device does not create a switch.

Completed activities shorter than five minutes merge into the preceding contiguous activity. This includes manual and confirmed entries. Exactly five minutes is retained, as is the first activity after a gap. Xuyu applies the duration rule before splitting at midnight.

## Privacy and development

The Mac ledger is in `~/Library/Application Support/Xuyu/journal-v1.json`. Home and work coordinates stay on the phone. Shared records can contain activity names, notes, timestamps and arrival or departure events. Nearby pairing keys are stored in Keychain. Keep pairing codes, device logs and unencrypted exports private.

Run `./Tools/swift.sh test` to exercise the core logic. The [development guide](Docs/Development.md) covers builds, tests, optional Shortcuts and packaging in Chinese. The repository includes the Shortcuts generator and excludes personal signing files.

[MIT License](LICENSE). Keep the copyright and permission notices with copies or substantial portions of the software.
