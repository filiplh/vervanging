import Foundation
import Observation
import VervangingCore

/// The Spelers screen's state: the roster, the player being edited (#149) with its own message, the add form's refusal
/// (#241), what is typed in either form (#304: it outlives the form, so a fold that moves the form from a sheet to the
/// column beside the list keeps it) and the last failed save, plus the season
/// totals from the team history (decision #26) and "Wis geschiedenis" (decision #10, #104). Every change is written to
/// the store at once (plan decision #38). The totals are the engine's `seasonSummary`; the screen only formats them.
///
/// The roster checks are ported from `public/js/setup.js` (`checkPlayer`, `byNumber`) with the same Dutch messages.
/// They live with the screen, not in VervangingCore, because they are entry checks for this screen rather than match
/// rules shared through `shared/examples/`.
@MainActor
@Observable
final class SpelersModel {
    static let maxName = 20
    static let maxNumber = 2

    private(set) var roster: Roster
    /// The player open in the edit form (#149); nil while nobody is edited. The add form never edits.
    private(set) var editingId: Int?
    /// What is typed in the edit form (#304), set from the player when it opens. Left as it is when the form closes, so
    /// a sheet on its way out does not change under the coach's eyes.
    var editName = ""
    var editNumber = ""
    /// Whether the add sheet is open (#241). Only the phone layout has that sheet; the wide layout shows the add form
    /// beside the list for as long as nobody is edited (#304).
    private(set) var adding = false
    /// What is typed in the add form (#304).
    var addName = ""
    var addNumber = ""
    /// The add sheet's line (#241): why an entry was refused. It belongs to the sheet: the screen clears it when the
    /// sheet opens and closes.
    var message = ""
    /// That the last change could not be written: set by a failed save, cleared only by the next save that works. It
    /// stays when the add sheet closes (review of #248): the player is on screen but not stored, and this line is the
    /// only sign of it, so it shows at the top of the list until a save works.
    private(set) var saveFailure = ""
    /// The line inside the edit sheet: why the edited values were refused (the same messages as the add sheet).
    private(set) var editMessage = ""
    /// The team history the totals come from, read again each time the screen opens.
    private(set) var history: History
    /// The line under Wis geschiedenis: "Geschiedenis gewist." or that saving failed. Empty until it is used.
    private(set) var historyMessage = ""
    private(set) var historyFailed = false

    @ObservationIgnored private let store: RosterStore
    @ObservationIgnored private let historyStore: HistoryStore

    /// `history` defaults to the history file beside the roster.
    init(store: RosterStore, history: HistoryStore? = nil) {
        self.store = store
        historyStore = history ?? HistoryStore(directory: store.fileURL.deletingLastPathComponent())
        roster = store.load()
        self.history = historyStore.load()
    }

    /// The season totals (`seasonSummary`): the number of saved matches and each player's total seconds.
    var season: SeasonSummary { history.seasonSummary() }

    /// A player's season total in seconds; 0 for a player in no saved match.
    func seasonSeconds(_ player: Player) -> Int { Self.wholeSeconds(season.totals[String(player.id)] ?? 0) }

    /// The engine's total as whole seconds for the screen, never trapping: a damaged history file can hold a finite
    /// value too large for `Int` (such as 1e20), or values whose sum is infinite. Those show as the largest `Int`; a
    /// value that is not a number or below 0 shows as 0. The engine's totals themselves are left as they are.
    nonisolated static func wholeSeconds(_ value: Double) -> Int {
        let rounded = value.rounded()
        guard rounded > 0 else { return 0 } // also NaN
        // Double(Int.max) is 2^63, one above Int.max, so a value at or above it does not fit.
        guard rounded < Double(Int.max) else { return Int.max }
        return Int(rounded)
    }

    /// Reads the history again, after a match ended or the history was cleared elsewhere.
    func reloadHistory() {
        history = historyStore.load()
    }

    /// "Wis geschiedenis" (`clearHistory`), after the screen has asked: no saved matches left, every total back to 0.
    func clearHistory(now: Date = .now) {
        let next = history.cleared(at: MatchStore.isoString(now))
        if historyStore.save(next) {
            history = next
            historyMessage = String(localized: "Geschiedenis gewist.")
            historyFailed = false
        } else {
            historyMessage = SetupModel.saveFailed
            historyFailed = true
        }
    }

    /// The number of saved matches as the season summary says it (#304): "Nog geen matchen", "1 match", "6 matchen".
    static func matchesText(_ matches: Int) -> String {
        switch matches {
        case 0: String(localized: "Nog geen matchen")
        case 1: String(localized: "1 match")
        default: String(localized: "\(matches) matchen")
        }
    }

    /// Opens Dit seizoen (#304) without the line a "Wis geschiedenis" left there before.
    func openSeason() {
        historyMessage = ""
        historyFailed = false
    }

    /// The line in Dit seizoen that says what the totals behind each name are (`seasonNote` in setup.js).
    static func seasonNote(_ matches: Int) -> String {
        switch matches {
        case 0: String(localized: "Speeltijd dit seizoen: nog geen matchen bewaard.")
        case 1: String(localized: "Speeltijd dit seizoen, over 1 bewaarde match.")
        default: String(localized: "Speeltijd dit seizoen, over \(matches) bewaarde matchen.")
        }
    }

    /// A season total as the web app writes it (`formatDuration`): m:ss, or h:mm:ss from an hour on.
    nonisolated static func formatDuration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 3600 { return formatSeconds(s) }
        return "\(s / 3600):" + String(format: "%02d:%02d", s / 60 % 60, s % 60)
    }

    var isFull: Bool { roster.players.count >= Roster.maxPlayers }
    var editing: Player? { roster.players.first { $0.id == editingId } }
    var sortedPlayers: [Player] { roster.players.sorted(by: Self.byNumber) }

    /// A Dutch message saying why the entry cannot be saved, or nil when it can (`checkPlayer` in setup.js). A
    /// number is taken when another player has the same number on the shirt (`RosterStore.sameJerseyNumber`).
    static func check(_ roster: Roster, name: String, number: String, editingId: Int?) -> String? {
        if editingId == nil && roster.players.count >= Roster.maxPlayers {
            return String(localized: "Maximaal \(Roster.maxPlayers) spelers.")
        }
        if name.isEmpty { return String(localized: "Vul een voornaam in.") }
        if name.count > maxName { return String(localized: "Een voornaam heeft hoogstens \(maxName) tekens.") }
        if !RosterStore.isJerseyNumber(number) { return String(localized: "Vul een rugnummer van 0 tot 99 in.") }
        // A player may keep the number already stored, even when an older roster holds both "7" and "07" (#214); then
        // only the exact same text clashes, as in the web app's `checkPlayer` (#213).
        let unchanged = roster.players.contains { $0.id == editingId && $0.number == number }
        if let taken = roster.players.first(where: {
            $0.id != editingId && (unchanged ? $0.number == number : RosterStore.sameJerseyNumber($0.number, number))
        }) {
            return String(localized: "Rugnummer \(number) is al van \(taken.name).")
        }
        return nil
    }

    /// Adds the entry from the add sheet. True when it was accepted.
    @discardableResult
    func submit(name rawName: String, number rawNumber: String) -> Bool {
        let (name, number) = Self.trimmed(rawName, rawNumber)
        if let error = Self.check(roster, name: name, number: number, editingId: nil) {
            message = error
            return false
        }
        message = ""
        persist(roster.adding(name: name, number: number))
        return true
    }

    /// Saves the sheet's values over the player being edited, with the same checks as adding (its own number is
    /// allowed). True when it was accepted and the sheet can close; otherwise `editMessage` says why.
    @discardableResult
    func saveEditing(name rawName: String, number rawNumber: String) -> Bool {
        guard let id = editingId, let index = roster.players.firstIndex(where: { $0.id == id }) else {
            cancelEditing()
            return true
        }
        let (name, number) = Self.trimmed(rawName, rawNumber)
        if let error = Self.check(roster, name: name, number: number, editingId: id) {
            editMessage = error
            return false
        }
        editMessage = ""
        message = ""
        var next = roster
        next.players[index] = Player(id: id, name: name, number: number)
        editingId = nil
        persist(next)
        return true
    }

    // MARK: - The two forms (#304)

    /// Adds what is typed in the add form; the fields clear for the next player when it was accepted.
    @discardableResult
    func submitTyped() -> Bool {
        guard submit(name: addName, number: addNumber) else { return false }
        addName = ""
        addNumber = ""
        return true
    }

    /// Saves what is typed in the edit form.
    @discardableResult
    func saveTyped() -> Bool { saveEditing(name: editName, number: editNumber) }

    /// Opens the add sheet with no refusal left from before (a failed save stays, see ``saveFailure``).
    func startAdding() {
        message = ""
        adding = true
    }

    /// The coach closed the add sheet: what was typed but not added goes with it, as does a refusal; a failed save stays.
    func stopAdding() {
        adding = false
        addName = ""
        addNumber = ""
        message = ""
    }

    /// The window changed between the phone layout, with its sheets, and the wide layout, with the form beside the list
    /// (a fold, an unfold, a turn). What is typed stays, in either form. Back on the phone the add sheet opens only when
    /// something was typed in it; the edit sheet opens by itself while a player is edited.
    func layoutChanged(isWide: Bool) {
        if isWide {
            adding = false
        } else {
            adding = editingId == nil && !(addName.isEmpty && addNumber.isEmpty)
        }
    }

    func startEditing(_ player: Player) {
        editingId = player.id
        editName = player.name
        editNumber = player.number
        editMessage = ""
    }

    func cancelEditing() {
        editingId = nil
        editMessage = ""
    }

    private nonisolated static func trimmed(_ name: String, _ number: String) -> (String, String) {
        (name.trimmingCharacters(in: .whitespacesAndNewlines), number.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func remove(_ player: Player) {
        if editingId == player.id { cancelEditing() }
        message = ""
        var next = roster
        next.players.removeAll { $0.id == player.id }
        persist(next)
    }

    private func persist(_ next: Roster) {
        roster = next
        if store.save(roster) {
            saveFailure = ""
        } else {
            // ⚠ New copy: the web app says "de browser weigert opslag"; on the phone it is the phone that refuses.
            saveFailure = String(localized: "Opslaan lukte niet: de telefoon weigert opslag.")
        }
    }

    /// By jersey number, then "7" before "07", then by name (`byNumber` in setup.js).
    nonisolated static func byNumber(_ a: Player, _ b: Player) -> Bool {
        let na = Int(a.number) ?? 0, nb = Int(b.number) ?? 0
        if na != nb { return na < nb }
        if a.number.count != b.number.count { return a.number.count < b.number.count }
        return a.name.compare(b.name, locale: Locale(identifier: "nl")) == .orderedAscending
    }
}
