import XCTest

/// Opening a tab the same way in every UI test file (#254).
///
/// Right after `launch()` the app's accessibility tree can already show the Spelers screen and its tab bar while the
/// simulator still shows the home screen and only then zooms the app's window in (seen in the recordings of all four
/// misses in PR #250's runs, on a loaded simulator). XCTest then found the Match tab not hittable, computed the hit
/// point {-1, -1} and tapped beside the tab bar, so the Match screen never opened. So: wait until the tab is hittable
/// and holds still, tap it, wait for its screen, and tap once more if the screen did not come.
extension XCUIApplication {
    /// The tab's button, in the app's own pair (#302): the bar at the bottom on the iPhone 17 Pro, the rail on the right
    /// or the header on the iPhone Duo. Each tab is a button with the tab's title and `tabs.<title in lower case>`,
    /// since the live screen's back button is called "Match" too. Without them (a build before #302), the system tab
    /// bar's button.
    @MainActor func tabButton(_ title: String) -> XCUIElement {
        let own = buttons["tabs.\(title.lowercased())"]
        if own.exists { return own }
        let inTabBar = tabBars.buttons[title]
        return inTabBar.exists ? inTabBar : buttons[title].firstMatch
    }

    /// Whether the app's own tabs (#302) are on screen.
    @MainActor var showsOwnTabs: Bool { buttons["tabs.spelers"].exists }

    /// The iPhone Duo's outer screen, which does not turn to landscape in the simulator (#263, the same rule as #265):
    /// the simulator's model identifier is the Duo's, `iPhone19,4` (the iPhone 17 Pro is `iPhone18,1`), and the app's
    /// main window is phone-sized, under 600 pt in one direction (the Duo's inner screen is at least 600 pt both ways).
    /// Without a model identifier it is not the Duo. A test that turns the phone decides this before any turn and skips
    /// on this screen only, by name; on every other screen a turn that does not happen fails. The debug canvas's own
    /// window is left out.
    @MainActor var isDuoOuterScreen: Bool {
        guard ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else { return false }
        let main = windows.matching(NSPredicate(format: "identifier != %@", "debug.canvas")).firstMatch
        guard main.appears(timeout: 5) else { return false }
        let size = main.frame.size
        return min(size.width, size.height) < 600
    }

    /// Waits until the tab exists, is hittable and sits in the same place on two reads 0.2 s apart. False when that
    /// does not happen within the timeout.
    @MainActor func waitUntilTabCanBeTapped(_ title: String, timeout: TimeInterval = 10) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        var last: CGRect?
        repeat {
            let tab = tabButton(title)
            if tab.exists, tab.isHittable {
                let frame = tab.frame
                if frame == last { return true }
                last = frame
            } else {
                last = nil
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        return false
    }

    /// After a launch onto a screen with the tab bar: fails, with the tab's frame and whether it was hittable, unless
    /// the app is really on screen within 10 s, which is when the tab can be tapped. Call it before the first action
    /// after a launch that opens no tab: a tap or a read of hittability while the window is not shown yet goes wrong.
    @MainActor func waitUntilOnScreen(tab title: String = "Spelers", file: StaticString = #filePath, line: UInt = #line) {
        let start = Date()
        guard waitUntilTabCanBeTapped(title) else {
            let tab = tabButton(title)
            XCTFail("The app was not on screen within 10 s of launch: the \(title) tab has exists \(tab.exists), "
                    + "frame \(tab.frame), isHittable \(tab.exists && tab.isHittable)", file: file, line: line)
            return
        }
        let waited = Date().timeIntervalSince(start)
        if waited > 1 { print("waitUntilOnScreen: waited \(String(format: "%.1f", waited)) s for the \(title) tab") }
    }

    /// Opens the tab and waits for its screen: the navigation bar with the tab's title. Taps a second time when the
    /// first tap did not open the screen within 5 s (a tap during the window's zoom misses). Fails with the tab's
    /// frame and whether it was hittable when the tab never can be tapped or the screen never opens.
    @MainActor func openTab(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let screen = navigationBars[title]
        for attempt in 1...2 {
            let start = Date()
            guard waitUntilTabCanBeTapped(title) else {
                let tab = tabButton(title)
                XCTFail("The \(title) tab could not be tapped within 10 s (try \(attempt)): exists \(tab.exists), "
                        + "frame \(tab.frame), isHittable \(tab.exists && tab.isHittable)", file: file, line: line)
                return
            }
            let waited = Date().timeIntervalSince(start)
            if waited > 1 { print("openTab: waited \(String(format: "%.1f", waited)) s for the \(title) tab (try \(attempt))") }
            tabButton(title).tap()
            if screen.appears(timeout: 5) {
                if attempt > 1 { print("openTab: the \(title) screen opened on the second tap") }
                return
            }
            print("openTab: the \(title) screen did not open after tap \(attempt)")
        }
        let tab = tabButton(title)
        XCTFail("The \(title) navigation bar did not appear after two taps on the \(title) tab: exists \(tab.exists), "
                + "frame \(tab.frame), isHittable \(tab.exists && tab.isHittable)", file: file, line: line)
    }
}

/// Spelers' own way to Match (#304): the one action at the bottom of the screen.
extension XCUIApplication {
    /// The button: "Naar Match", "Terug naar de match · Blok 5" or "Bekijk resultaat".
    @MainActor var matchShortcut: XCUIElement { buttons["spelers.match"] }

    /// Waits until the button reads `title`, can be tapped (or not, with `enabled` false) and is on screen.
    @MainActor func expectMatchShortcut(_ title: String, enabled: Bool = true, file: StaticString = #filePath,
                                        line: UInt = #line) {
        let button = matchShortcut
        XCTAssertTrue(button.waitUntil(NSPredicate(format: "label == %@", title)),
                      "Spelers' action reads \(button.exists ? button.label : "nothing"), not \(title)", file: file, line: line)
        XCTAssertEqual(button.isEnabled, enabled, "\(title) can\(enabled ? "" : "not") be tapped", file: file, line: line)
    }

    /// Checks the button's words and taps it. The Match tab is selected afterwards; the caller checks which screen came.
    @MainActor func tapMatchShortcut(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        expectMatchShortcut(title, file: file, line: line)
        matchShortcut.waitUntilStill()
        matchShortcut.tap()
        XCTAssertTrue(tabButton("Match").waitUntil(NSPredicate(format: "isSelected == true")),
                      "\(title) selects the Match tab", file: file, line: line)
    }
}

/// Waits that answer at once when the thing is already there (#287).
///
/// `waitForExistence(timeout:)` and `XCTNSPredicateExpectation` do their first check a full second after they start,
/// also when the element is already on screen: in the result bundles of the full run on main, every call took 1.0 to
/// 1.1 s before its first check, about a third of the time of most UI tests (a plain `exists` takes about 50 ms). These
/// check first, then poll every 0.1 s, so a wait that is already satisfied costs one query, and one that is not
/// still waits the whole timeout and fails when the element or the value never comes.
extension XCUIElement {
    /// `waitForExistence(timeout:)`, with the first check at once and a poll every 0.1 s.
    @MainActor func appears(timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < end
        return exists
    }

    /// `appears(timeout:)`, then waits until the element holds still: for the item of a menu that is still opening, a
    /// tap on it during the opening waits for an idle app that never comes (the full run hung for 54 minutes in the tap
    /// on an In the zone item, #287, with the app itself idle).
    @MainActor func appearsAndStill(timeout: TimeInterval) -> Bool {
        guard appears(timeout: timeout) else { return false }
        waitUntilStill(timeout: 2)
        return true
    }

    /// Waits until the element exists and the predicate holds for it (a property such as its label, value or
    /// `isEnabled`), checking at once and then every 0.1 s.
    @MainActor func waitUntil(_ predicate: NSPredicate, timeout: TimeInterval = 5) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if exists, predicate.evaluate(with: self) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < end
        return exists && predicate.evaluate(with: self)
    }

    /// Waits until the element is gone, checking at once and then every 0.1 s.
    @MainActor func waitUntilGone(timeout: TimeInterval = 5) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if !exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < end
        return !exists
    }

    /// Waits until the element's frame holds still between two reads 0.2 s apart (a sheet or bar that is still sliding
    /// in or out has no settled frame, and a tap, a swipe or a screenshot of it then goes wrong). Gives up after the
    /// timeout, without failing: what the test does next says whether it was ready.
    @MainActor func waitUntilStill(timeout: TimeInterval = 3) {
        let end = Date().addingTimeInterval(timeout)
        var last: CGRect?
        repeat {
            guard exists else { return }
            let now = frame
            if now == last { return }
            last = now
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
    }
}
