import XCTest

final class GalleriaUploaderUITests: XCTestCase {

    #if DEBUG || targetEnvironment(simulator)
    @MainActor
    private func reviewApp(largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchArguments.append("-GalleriaOffline")
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        return app
    }

    @MainActor
    func testAccessibility() throws {
        let app = reviewApp()
        // Place both statuses fully above the pinned upload toolbar for pixel sampling.
        app.launchArguments.append("-GalleriaStatusPair")
        app.launch()
        XCTAssertTrue(app.buttons["AlbumPicker"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["New"].isHittable)
        XCTAssertTrue(app.buttons["Remove Sample 1.jpg"].isHittable)
        XCTAssertTrue(app.buttons["Choose from Photo Library"].exists)
        XCTAssertTrue(app.staticTexts["Ready · 512 bytes"].exists)
        XCTAssertTrue(app.staticTexts["Uploaded as Sample 4.jpg"].exists)
        XCTAssertGreaterThanOrEqual(app.buttons["Clear completed"].frame.height + 0.0001, 44)
        try app.performAccessibilityAudit()
    }

    @MainActor
    func testAccessibilityLargeText() throws {
        let app = reviewApp(largeText: true)
        app.launch()
        XCTAssertTrue(app.buttons["AlbumPicker"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["New"].isHittable)
        continueAfterFailure = true
        XCTAssertTrue(app.buttons["Choose from Photo Library"].exists)
        XCTAssertTrue(app.staticTexts["Ready · 512 bytes"].firstMatch.exists)
        try app.performAccessibilityAudit(for: [.textClipped, .sufficientElementDescription, .hitRegion])
    }

    @MainActor
    func testPerformanceBudgets() {
        let app = reviewApp()
        let start = ProcessInfo.processInfo.systemUptime
        app.launch()
        XCTAssertTrue(app.buttons["AlbumPicker"].waitForExistence(timeout: 8))
        let launch = ProcessInfo.processInfo.systemUptime - start
        print("Launch to content including XCTest overhead: \(launch) s")
        XCTAssertLessThan(launch, 8)
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 4))
        let options = XCTMeasureOptions()
        options.iterationCount = 2
        // XCTest discards a warm-up. Also bound the very first interaction.
        var round = 0
        measure(metrics: [XCTMemoryMetric(application: app),
                          XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            let began = ProcessInfo.processInfo.systemUptime
            list.swipeUp(velocity: .fast)
            list.swipeDown(velocity: .fast)
            let elapsed = ProcessInfo.processInfo.systemUptime - began
            print("Scroll round \(round) including XCTest waits: \(elapsed) s")
            XCTAssertLessThan(elapsed, 9)
            round += 1
        }
        XCTAssertTrue(app.buttons["AlbumPicker"].exists)
    }
    #endif

    @MainActor
    func testOfflineQueueNavigation() throws {
        #if !DEBUG && !targetEnvironment(simulator)
        throw XCTSkip("The offline fixture is available in Debug builds and Simulator.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-GalleriaOffline"]
        app.launch()
        let seed: UInt64 = 20261224
        var state = seed
        func draw(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 32) % UInt64(limit))
        }
        func assertPresent(_ element: XCUIElement, line: UInt = #line) {
            XCTAssertTrue(element.exists || element.waitForExistence(timeout: 3), line: line)
        }
        var remaining = Array(1...64)
        var album = "Studio"
        XCTAssertTrue(app.staticTexts["Upload Queue (64)"].waitForExistence(timeout: 10))
        // Draw without replacement so every run covers all controls, in a seeded order.
        var actions = ["account", "account", "album", "album", "new", "clear", "remove", "remove", "scroll", "scroll"]
        while !actions.isEmpty {
            let action = actions.remove(at: draw(actions.count))
            XCTContext.runActivity(named: "seed=\(seed) step=\(10 - actions.count) \(action)") { _ in
                switch action {
                case "account":
                    app.buttons["Account and settings"].tap()
                    // LabeledContent can expose a single “Account, Sample User” accessibility element.
                    assertPresent(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Sample User")).firstMatch)
                    if draw(2) == 0 {
                        // Swipe across the sheet, beyond the navigation bar's 54-point height.
                        let top = app.navigationBars["Account"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
                        top.press(forDuration: 0.1, thenDragTo: bottom)
                    } else {
                        app.buttons["Done"].tap()
                    }
                    XCTAssertTrue(app.navigationBars["Account"].waitForNonExistence(timeout: 3))
                case "album":
                    album = album == "Studio" ? "Coast" : "Studio"
                    app.buttons["AlbumPicker"].tap()
                    app.buttons[album].tap()
                case "new":
                    app.buttons["New"].tap()
                    let alert = app.alerts["New Album"]
                    assertPresent(alert)
                    alert.buttons["Cancel"].tap()
                case "clear":
                    app.buttons["Clear completed"].tap()
                    remaining.removeAll { $0.isMultiple(of: 4) }
                    XCTAssertFalse(app.buttons["Clear completed"].exists)
                case "remove":
                    let index = remaining.remove(at: draw(2))
                    let button = app.buttons["Remove Sample \(index).jpg"]
                    button.tap()
                    XCTAssertTrue(button.waitForNonExistence(timeout: 3))
                default:
                    let list = app.scrollViews.firstMatch
                    let repeats = 2 + draw(2)
                    let start = ProcessInfo.processInfo.systemUptime
                    for _ in 0..<repeats { list.swipeUp(velocity: .fast) }
                    XCTAssertFalse(app.buttons["New"].isHittable)
                    for _ in 0...repeats where !app.buttons["New"].isHittable { list.swipeDown(velocity: .fast) }
                    XCTAssertTrue(app.buttons["New"].isHittable)
                    print("Galleria scroll round trip \(repeats) fast swipes up, \(ProcessInfo.processInfo.systemUptime - start)s including XCTest idle waits")
                }
                let count = remaining.filter { !$0.isMultiple(of: 4) }.count
                assertPresent(app.staticTexts["Upload Queue (\(remaining.count))"])
                assertPresent(app.buttons["Upload \(count) Photos to \(album)"])
                XCTAssertEqual(app.state, .runningForeground)
            }
        }
        #endif
    }
}
