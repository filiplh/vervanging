import SwiftUI

/// Reads the line under an action out loud with VoiceOver, right after the action (#180), as the web app's status line
/// does (#203). The line changes in place on the screen, and VoiceOver reads a changed text by itself only while it has
/// the focus, which after a tap is on the button, so without this a coach using VoiceOver would not hear the
/// confirmation, or why a tap was refused, unless they went looking for it. Nothing is posted for an empty line, and
/// with VoiceOver off the system ignores the post.
///
/// ⚠ Not heard with VoiceOver itself: the UI tests read what was posted from the debug probe, not what was spoken.
@MainActor
enum Announcer {
    static func post(_ text: String) {
        guard !text.isEmpty else { return }
        var announcement = AttributedString(text)
        // High, so the button's own read-out after the tap does not drop it.
        announcement.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(announcement).post()
        #if DEBUG
        record.count += 1
        record.last = text
        #endif
    }

    #if DEBUG
    /// What was posted last, and how many posts there were, for ``AnnouncementProbe``. Debug builds only.
    @Observable final class Record {
        var count = 0
        var last = ""
    }

    static let record = Record()
    #endif
}

#if DEBUG
/// Lets the UI tests read what VoiceOver was last asked to read (#180): an invisible element whose value is the number of
/// posts and the last text, "2: Wissel gedaan: blok 3.". Debug builds only.
struct AnnouncementProbe: View {
    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityIdentifier("debug.announcement")
            .accessibilityValue(Text(verbatim: "\(Announcer.record.count): \(Announcer.record.last)"))
    }
}
#endif

#if DEBUG
/// Lets the UI tests read which accessibility settings the screen sees (#180), so a screenshot pass that claims Increase
/// Contrast, Reduce Transparency or Reduce Motion fails when the simulator did not turn it on: an invisible element whose
/// value is "contrast=on transparency=off motion=off". Debug builds only.
struct AccessibilitySettingsProbe: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let on = { (flag: Bool) in flag ? "on" : "off" }
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityIdentifier("debug.accessibility")
            .accessibilityValue(Text(verbatim: "contrast=\(on(contrast == .increased)) "
                + "transparency=\(on(reduceTransparency)) motion=\(on(reduceMotion))"))
    }
}
#endif
