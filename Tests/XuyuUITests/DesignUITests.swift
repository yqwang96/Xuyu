import XCTest

/// Only runs against an isolated editor journal or the in-memory device sample.
/// Device tests inspect controls without enabling any connection or GPS.
@MainActor
final class DesignUITests: XCTestCase {
    private func start(_ screen: String = "editor") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["XUYU_DESIGN"] = screen
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let identifier: String
        switch screen {
        case "devices", "offline": identifier = "device.cloud"
        case "review": identifier = "review.adjust"
        default: identifier = "edit.start"
        }
        XCTAssertTrue(app.buttons[identifier].waitForExistence(timeout: 12))
        return app
    }

    private func checkTime(_ app: XCUIApplication, _ key: String, _ time: String) {
        let endpoint = app.buttons["edit." + key]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 4))
        XCTAssertTrue((endpoint.value as? String)?.hasSuffix(time) == true, String(describing: endpoint.value))
    }

    func testReviewGapAndJourneyOpenTheirOwnTimes() {
        let app = start("review")
        let gap = app.buttons["review.fill.10:10"]
        XCTAssertTrue(gap.waitForExistence(timeout: 4))
        gap.tap()
        checkTime(app, "start", "10:10")
        checkTime(app, "end", "10:30")
        app.buttons["edit.cancel"].tap()
        app.buttons["review.adjust"].tap()
        checkTime(app, "start", "18:05")
        checkTime(app, "end", "18:50")
        app.buttons["edit.cancel"].tap()
        XCTAssertTrue(app.buttons["review.confirm"].waitForExistence(timeout: 4))
    }

    func testTimelineActivityAndDateControls() {
        let app = start("brief")
        app.buttons["edit.cancel"].tap()
        let action = app.buttons["activity.commute"]
        XCTAssertTrue(action.waitForExistence(timeout: 4))
        action.tap()
        XCTAssertTrue(action.label.contains("正在通勤"))
        let pause = app.buttons["timer.pause"]
        pause.tap()
        XCTAssertFalse(pause.exists)
        app.navigationBars.buttons["撤销"].tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        XCTAssertTrue(action.label.contains("正在通勤"))
        app.buttons["timeline.previous"].tap()
        let today = app.buttons["timeline.today"]
        XCTAssertTrue(today.waitForExistence(timeout: 4))
        today.tap()
        XCTAssertFalse(today.exists)
        XCTAssertFalse(app.buttons["timeline.next"].isEnabled)
    }

    func testDurationTagSaveAndReopen() {
        let app = start()
        checkTime(app, "start", "08:10")
        app.buttons["edit.duration.60"].tap()
        checkTime(app, "start", "07:40")
        checkTime(app, "end", "08:40")
        app.buttons["edit.tag.会议"].tap()
        XCTAssertEqual(app.textFields["edit.note"].value as? String, "会议")
        app.buttons["edit.save"].tap()
        XCTAssertTrue(app.tabBars.buttons["今天"].waitForExistence(timeout: 4))
        app.swipeUp()
        let span = app.buttons.matching(NSPredicate(format: "label CONTAINS '会议' AND label CONTAINS '07:40'")).firstMatch
        XCTAssertTrue(span.waitForExistence(timeout: 4))
        span.tap()
        checkTime(app, "start", "07:40")
        checkTime(app, "end", "08:40")
        XCTAssertEqual(app.textFields["edit.note"].value as? String, "会议")
        app.buttons["edit.cancel"].tap()
    }

    func testClockWheelsOnlyChangeTheSelectedTime() {
        let app = start()
        let date = app.buttons["edit.date"].label
        app.buttons["edit.start"].tap()
        let wheels = app.pickerWheels
        XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 5))
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "Alarm-wheels"
        picture.lifetime = .keepAlways
        add(picture)
        XCTAssertEqual(wheels.count, 2, "Only hour and minute belong in this sheet")
        XCTAssertFalse(app.staticTexts["日期"].exists)
        let hour = wheels.element(boundBy: 0)
        let minute = wheels.element(boundBy: 1)
        XCTAssertTrue((hour.value as? String)?.hasPrefix("08") == true)
        XCTAssertTrue((minute.value as? String)?.hasPrefix("10") == true)
        // The spoken label has a unit (08点), while the selectable value is 08.
        hour.adjust(toPickerWheelValue: "11")
        minute.adjust(toPickerWheelValue: "42")
        app.buttons["edit.time.cancel"].tap()
        checkTime(app, "start", "08:10")
        app.buttons["edit.end"].tap()
        XCTAssertTrue(wheels.firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue((minute.value as? String)?.hasPrefix("40") == true)
        minute.adjust(toPickerWheelValue: "55")
        app.buttons["edit.time.done"].tap()
        checkTime(app, "start", "08:10")
        checkTime(app, "end", "08:55")
        XCTAssertEqual(app.buttons["edit.date"].label, date)
    }

    func testMidnightStepAndCalendarAreSeparate() {
        let app = start("overnight")
        let date = app.buttons["edit.date"]
        let before = date.label
        checkTime(app, "start", "23:38")
        checkTime(app, "end", "23:58")
        app.buttons["edit.end"].tap()
        app.buttons["edit.shift.5"].tap()
        XCTAssertTrue(app.staticTexts["edit.time.dayOffset"].waitForExistence(timeout: 3))
        app.buttons["edit.time.done"].tap()
        checkTime(app, "end", "00:03")
        XCTAssertTrue((app.buttons["edit.end"].value as? String)?.contains("次日") == true)
        XCTAssertNotEqual(date.label, before)
        XCTAssertTrue(app.buttons["edit.save"].isEnabled)
        date.tap()
        XCTAssertTrue(app.buttons["edit.date.done"].waitForExistence(timeout: 4))
        // At large text sizes the same scope is a menu, not a segmented control.
        let scope = app.buttons["edit.date.scope"]
        if scope.exists { scope.tap() }
        let onlyEnd = app.buttons["仅结束"]
        XCTAssertTrue(onlyEnd.waitForExistence(timeout: 3))
        onlyEnd.tap()
        let snapshot = XCTAttachment(screenshot: app.screenshot())
        snapshot.name = "Calendar-scope"
        snapshot.lifetime = .keepAlways
        add(snapshot)
        app.buttons["edit.date.cancel"].tap()
        checkTime(app, "start", "23:38")
        checkTime(app, "end", "00:03")
        app.buttons["edit.end"].tap()
        app.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: "22")
        app.buttons["edit.time.done"].tap()
        checkTime(app, "end", "00:22")
        XCTAssertTrue((app.buttons["edit.end"].value as? String)?.contains("次日") == true)
    }

    func testAdjustEndpointChangeActivityAndDiscard() {
        let app = start()
        app.buttons["edit.start"].tap()
        let minus = app.buttons["edit.shift.-5"]
        XCTAssertTrue(minus.waitForExistence(timeout: 4))
        minus.tap()
        app.buttons["edit.time.done"].tap()
        checkTime(app, "start", "08:05")
        checkTime(app, "end", "08:40")
        app.buttons["edit.activity"].tap()
        app.buttons["通勤"].firstMatch.tap()
        XCTAssertTrue(app.buttons["edit.tag.上班"].waitForExistence(timeout: 3))
        app.buttons["edit.tag.上班"].tap()
        app.buttons["edit.cancel"].tap()
        let stats = app.tabBars.buttons["统计"]
        XCTAssertTrue(stats.waitForExistence(timeout: 4))
        stats.tap()
        XCTAssertTrue(app.buttons["report.preview"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["report.export"].isEnabled)
    }

    func testSyncErrorAndManualPairingDetails() {
        let app = start("devices")
        let detail = app.staticTexts["device.cloud.details"]
        XCTAssertFalse(detail.exists)
        XCTAssertTrue(app.buttons["device.refresh"].label.contains("重试"))
        app.buttons["device.cloud.more"].tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 3))
        XCTAssertTrue(detail.label.contains("iCloud 账户"))
        XCTAssertTrue(app.buttons["device.changeCloud"].exists)
        XCTAssertTrue(app.buttons["device.pauseCloud"].exists)
        app.buttons["device.cloud"].tap()
        XCTAssertFalse(detail.exists)
        app.buttons["device.nearby.more"].tap()
        app.buttons["device.manual"].tap()
        XCTAssertTrue(app.buttons["核对设备"].waitForExistence(timeout: 4))
        app.buttons["device.nearby"].tap()
        XCTAssertFalse(app.buttons["device.manual"].exists)
    }

    func testCalendarCancelledAdjustmentAndInvalidRange() {
        let app = start()
        app.buttons["edit.date"].tap()
        let calendarDone = app.buttons["edit.date.done"]
        XCTAssertTrue(calendarDone.waitForExistence(timeout: 4))
        calendarDone.tap()
        checkTime(app, "start", "08:10")
        app.buttons["edit.end"].tap()
        app.buttons["edit.shift.-15"].tap()
        app.buttons["edit.time.cancel"].tap()
        checkTime(app, "end", "08:40")
        app.buttons["edit.end"].tap()
        app.buttons["edit.shift.-15"].tap()
        app.buttons["edit.shift.-15"].tap()
        app.buttons["edit.time.done"].tap()
        checkTime(app, "end", "08:10")
        XCTAssertFalse(app.buttons["edit.save"].isEnabled)
        app.buttons["edit.duration.15"].tap()
        checkTime(app, "start", "07:55")
        XCTAssertTrue(app.buttons["edit.save"].isEnabled)
    }

    func testJourneyStopAndConfirmation() {
        let app = start("journey")
        checkTime(app, "start", "07:55")
        checkTime(app, "end", "08:40")
        app.switches["edit.stop"].tap()
        checkTime(app, "pauseStart", "08:10")
        checkTime(app, "pauseEnd", "08:25")
        app.buttons["edit.pauseEnd"].tap()
        app.buttons["edit.shift.-5"].tap()
        app.buttons["edit.time.done"].tap()
        checkTime(app, "pauseEnd", "08:20")
        XCTAssertTrue(app.staticTexts["计入生活 10分钟"].exists)
        app.buttons["edit.save"].tap()
        XCTAssertTrue(app.tabBars.buttons["今天"].waitForExistence(timeout: 4))
        app.swipeUp()
        let errand = app.buttons.matching(NSPredicate(format: "label CONTAINS '生活' AND label CONTAINS '08:10' AND label CONTAINS '08:20'"))
        XCTAssertTrue(errand.firstMatch.waitForExistence(timeout: 4))
    }

    func testOfflineLocationAndBackupAreDiscoverable() {
        let app = start("offline")
        XCTAssertTrue(app.buttons["device.pickCloud"].exists)
        XCTAssertFalse(app.buttons["device.refresh"].exists)
        app.buttons["device.location"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "设为当前位置").count, 2)
        app.buttons["device.location.more"].tap()
        app.swipeUp()
        app.buttons["device.mac"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '开启并配对'")).firstMatch.exists)
        app.buttons["device.mac"].tap()
        app.buttons["device.transfer"].tap()
        XCTAssertTrue(app.buttons["导入记录"].exists)
        XCTAssertTrue(app.buttons["导出账本"].exists)
    }

    func testShortManualEditExplainsTargetAndCanBeUndone() {
        let app = start("brief")
        checkTime(app, "start", "08:37")
        let notice = app.staticTexts["edit.notice"]
        XCTAssertTrue(notice.label.contains("并入「工作」"))
        app.buttons["edit.duration.15"].tap()
        XCTAssertFalse(notice.label.contains("并入"))
        app.buttons["edit.cancel"].tap()
        app.terminate()
        let second = start("brief")
        second.buttons["edit.save"].tap()
        second.swipeUp()
        let merges = second.buttons["timeline.merges"]
        XCTAssertTrue(merges.waitForExistence(timeout: 4))
        merges.tap()
        XCTAssertTrue(second.staticTexts["timeline.merge.detail"].label.contains("通勤 → 工作"))
        second.swipeUp()
        let screenshot = XCTAttachment(screenshot: second.screenshot())
        screenshot.name = "ShortActivity"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        second.navigationBars.buttons["撤销"].tap()
        XCTAssertFalse(merges.exists)
    }

    func testShortTripConfirmationKeepsArrivalAndExplainsMerge() {
        let app = start("shortTrip")
        let notice = app.staticTexts["edit.notice"].label
        XCTAssertTrue(notice.contains("并入「生活」") && notice.contains("08:40 起记「工作」"))
        app.buttons["edit.save"].tap()
        XCTAssertTrue(app.tabBars.buttons["今天"].waitForExistence(timeout: 4))
        app.swipeUp()
        app.buttons["timeline.merges"].tap()
        XCTAssertTrue(app.staticTexts["timeline.merge.detail"].label.contains("通勤 → 生活"))
        let started = app.buttons.matching(NSPredicate(format: "label CONTAINS '工作' AND label CONTAINS '08:40'"))
        XCTAssertTrue(started.firstMatch.exists)
    }

    func testShortTripReviewExplainsQuickConfirmation() {
        let app = start("shortTrip")
        app.buttons["edit.cancel"].tap()
        app.tabBars.buttons["核对"].tap()
        let notice = app.staticTexts["review.shortNotice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 4))
        XCTAssertTrue(notice.label.contains("并入「生活」"))
        app.buttons["确认并转工作"].firstMatch.tap()
        XCTAssertFalse(notice.exists)
        app.tabBars.buttons["今天"].tap()
        app.swipeUp()
        XCTAssertTrue(app.buttons["timeline.merges"].waitForExistence(timeout: 4))
    }

    func testHandoffIsAutomaticAndExplainsOnlyTheCutPart() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["XUYU_DESIGN"] = "handoff"
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let control = app.buttons["timeline.devices"]
        XCTAssertTrue(control.waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["timeline.device.cut"].exists)
        app.swipeUp()
        control.tap()
        let detail = app.staticTexts["timeline.device.cut"]
        XCTAssertTrue(detail.waitForExistence(timeout: 4))
        XCTAssertTrue(detail.label.contains("12:00") && detail.label.contains("10:30"))
        XCTAssertEqual(app.staticTexts["timeline.device.transition"].label, "Mac 工作 → iPhone 通勤")
        app.swipeUp()
        let work = app.buttons.matching(NSPredicate(format: "label CONTAINS '研发' AND label CONTAINS '09:00' AND label CONTAINS '10:30'"))
        let commute = app.buttons.matching(NSPredicate(format: "label CONTAINS '出差' AND label CONTAINS '10:30' AND label CONTAINS '11:00'"))
        XCTAssertEqual(work.count, 1)
        XCTAssertEqual(commute.count, 1)
        XCTAssertTrue(app.staticTexts["1小时30分"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Handoff"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        control.tap()
        XCTAssertFalse(detail.exists)
        app.navigationBars.buttons["撤销"].tap()
        XCTAssertFalse(control.exists)
        XCTAssertEqual(commute.count, 1)
        XCTAssertEqual(work.count, 0)
    }
}
