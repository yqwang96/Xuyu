import XCTest

/// Simulator-only. Each test launches a fresh in-memory, unsynced TimeStore.
@MainActor
final class AnalyticsUITests: XCTestCase {
    private func start(_ mode: String = "week") -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["XUYU_ANALYTICS"] = mode
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.buttons["report.range"].waitForExistence(timeout: 12))
        return app
    }

    func testPeriodsAndDateJump() {
        let app = start()
        let range = app.buttons["report.range"]
        XCTAssertTrue(range.label.contains("21"))
        XCTAssertFalse(app.buttons["report.next"].isEnabled)
        app.buttons["report.previous"].tap()
        XCTAssertTrue(range.label.contains("14"))
        XCTAssertTrue(app.buttons["report.next"].isEnabled)
        app.buttons["report.range"].tap()
        app.buttons["report.today"].tap()
        XCTAssertTrue(range.label.contains("21"))
        let periods = app.segmentedControls.firstMatch
        periods.buttons["月"].tap()
        XCTAssertTrue(range.label.hasSuffix("12月"))
        periods.buttons["年"].tap()
        XCTAssertEqual(range.label, "2026年")
        periods.buttons["日"].tap()
        XCTAssertTrue(range.label.hasSuffix("27日"))
    }

    func testChartAndTimeline() {
        let app = start()
        let plot = app.descendants(matching: .any)["report.chart"].firstMatch
        XCTAssertTrue(plot.waitForExistence(timeout: 3))
        let column = plot.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.5))
        column.tap()
        let reset = app.buttons["report.clearSelection"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        XCTAssertTrue(reset.label.contains("23日"))
        XCTAssertTrue(app.buttons["report.expand"].label.contains("12月23日分布"))
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "Selected-day"
        detail.lifetime = .keepAlways
        add(detail)
        reset.tap()
        XCTAssertFalse(reset.exists)
        XCTAssertTrue(app.buttons["report.expand"].label.contains("时间分布"))
        column.tap()
        app.buttons["report.openBucket"].tap()
        XCTAssertTrue(app.tabBars.buttons["今天"].isSelected)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '12月23日'")).firstMatch.waitForExistence(timeout: 3))
    }

    func testCategoryFilterAndExpandedDistribution() {
        let app = start()
        app.buttons["report.legend.commute"].tap()
        let metric = app.buttons["report.metric"]
        XCTAssertTrue(metric.label.hasSuffix("通勤"))
        metric.tap()
        app.buttons["全部活动"].firstMatch.tap()
        XCTAssertTrue(metric.label.hasSuffix("全部活动"))
        app.buttons["report.expand"].tap()
        app.swipeUp()
        let sleep = app.buttons["report.activity.sleep"]
        XCTAssertTrue(sleep.waitForExistence(timeout: 4))
        sleep.tap()
        XCTAssertTrue(metric.label.hasSuffix("睡眠"))
        XCTAssertTrue(app.buttons["report.export"].isEnabled)
    }

    func testReadOnlyExampleAndEmptyJournal() {
        let app = start("empty")
        let preview = app.buttons["report.preview"]
        XCTAssertFalse(app.buttons["report.export"].isEnabled)
        preview.tap()
        XCTAssertTrue(app.buttons["退出示例"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["report.export"].exists)
        app.segmentedControls.buttons["年"].tap()
        app.buttons["退出示例"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["report.export"].isEnabled)
        app.buttons["去记录"].tap()
        XCTAssertTrue(app.tabBars.buttons["今天"].isSelected)
    }

    func testDayWithNoWorkCanInspectRecordedActivities() {
        let app = start()
        app.segmentedControls.buttons["日"].tap()
        let all = app.buttons["查看全部活动"]
        XCTAssertTrue(all.waitForExistence(timeout: 3))
        all.tap()
        XCTAssertTrue(app.buttons["report.metric"].label.hasSuffix("全部活动"))
        XCTAssertTrue(app.descendants(matching: .any)["report.chart"].firstMatch.exists)
    }

    func testMonthFromYearAndPeakDay() {
        let app = start("year")
        let plot = app.descendants(matching: .any)["report.chart"].firstMatch
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.48)).tap()
        app.buttons["report.openBucket"].tap()
        XCTAssertTrue(app.buttons["report.range"].label.hasSuffix("3月"))
        app.swipeUp()
        let peak = app.buttons["report.peak"]
        XCTAssertTrue(peak.waitForExistence(timeout: 4))
        peak.tap()
        XCTAssertTrue(app.tabBars.buttons["今天"].isSelected)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '3月31日'")).firstMatch.waitForExistence(timeout: 3))
    }
}
