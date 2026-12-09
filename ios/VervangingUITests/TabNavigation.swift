import XCTest

/// Opening a tab the same way in every UI test file (#254).
///
/// Right after `launch()` the app's accessibility tree can already show the Spelers screen and its tab bar while the
/// simulator still shows the home screen and only then zooms the app's window in (seen in the recordings of all four
/// misses in PR #250's runs, on a loaded simulator). XCTest then found the Match tab not hittable, computed the hit
/// point {-1, -1} and tapped beside the tab bar, so the Match screen never opened. So: wait until the tab is hittable
/// and holds still, tap it, wait for its screen, and tap once more if the screen did not come.
extension XCUIApplication {
    /// The tab's button: in the tab bar on the iPhone 17 Pro, in the system's side rail on the iPhone Duo's outer
    /// screen. iOS 27 shows each tab as a button with the tab's title.
    @MainActor func tabButton(_ title: String) -> XCUIElement {
        let inTabBar = tabBars.buttons[title]
        return inTabBar.exists ? inTabBar : buttons[title].firstMatch
    }

    /// The iPhone Duo's outer screen, which does not turn to landscape in the simulator (#263, the same rule as #265):
    /// the simulator's model identifier is the Duo's, `iPhone19,4` (the iPhone 17 Pro is `iPhone18,1`), and the app's
    /// main window is phone-sized, under 600 pt in one direction (the Duo's inner screen is at least 600 pt both ways).
    /// Without a model identifier it is not the Duo. A test that turns the phone decides this before any turn and skips
    /// on this screen only, by name; on every other screen a turn that does not happen fails. The debug canvas's own
    /// window is left out.
    @MainActor var isDuoOuterScreen: Bool {
        guard ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4" else { return false }
        let main = windows.matching(NSPredicate(format: "identifier != %@", "debug.canvas")).firstMatch
        guard main.waitForExistence(timeout: 5) else { return false }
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
            if screen.waitForExistence(timeout: 5) {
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
