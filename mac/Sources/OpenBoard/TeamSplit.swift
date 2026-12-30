import Foundation
import NaturalLanguage
import OpenBoardCore

/// The assistant's Split into Team Tasks: one work item becomes a card for each team that has a part
/// in it (UX, FE, BE, QA…). This file holds everything that doesn't need the model, so it runs and is
/// tested on any Mac: the teams, the prompt, and turning the model's answer into proposals that use
/// the project's own labels. `LocalAssistant` runs the model.
enum TeamSplit {
    /// The teams the model may pick from, with what each one does, in the order cards are listed.
    static let teams: [(name: String, role: String)] = [
        ("UX", "designs flows, wording, and layouts before they are built"),
        ("FE", "builds screens and client logic in the app"),
        ("BE", "builds APIs, data, server jobs, and store integrations"),
        ("DevOps", "builds, deploys, and monitors; only when the feature clearly needs it"),
        ("Security", "reviews data, keys, and access; only when the feature clearly needs it"),
        ("Legal", "writes consent and policy texts; only when the feature clearly needs it"),
        ("QA", "tests the finished feature, including edge cases"),
    ]
    static let minimumCards = 2
    static let maximumCards = 6
    static let maximumChecks = 4
    /// Notes past this are left out of the prompt; the on-device model has a small context.
    static let notesLimit = 1500

    static var instructions: String {
        let roles = teams.map { "- \($0.name): \($0.role)." }.joined(separator: "\n")
        return """
        You plan software work for a small product team. Split one feature into cards. Each card is done by one team:
        \(roles)
        Make \(minimumCards) to \(maximumCards - 1) cards. Always add exactly one QA card.
        Never give a design task to BE or a server task to FE.
        Titles start with a verb and do not repeat the team name.
        """
    }

    /// What the model is asked, in the language the item is written in.
    static func prompt(title: String, notes: String) -> String {
        let notes = String(notes.prefix(notesLimit))
        return """
        Write every title and check in \(language(of: title + "\n" + notes)).
        Feature: \(title)
        Notes: \(notes.isEmpty ? "none" : notes)
        """
    }

    /// The language's English name, which the model follows better than a code. English when unsure.
    static func language(of text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let code = recognizer.dominantLanguage?.rawValue else { return "English" }
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }

    /// The model's answer, in the shape `LocalAssistant` asks for.
    struct Answer: Decodable, Equatable {
        var cards: [Card]
    }

    struct Card: Decodable, Equatable {
        var team: String
        var title: String
        var checks: [String]
    }

    /// A card the user can still change or leave out before anything is added to the board.
    struct Proposal: Identifiable, Equatable {
        let id: Int
        var isIncluded = true
        var team: String
        var title: String
        var notes: String
        var labelIDs: Set<String>
    }

    /// Turns the model's JSON into proposals. A team gets the project's label of the same name (any
    /// case) when there is one; the source item's other labels (MVP, V1.1) carry over and its team
    /// labels don't. Titles get the `[TEAM]` prefix the board uses, checks become a checklist under a
    /// line naming the source item, and cards are listed in the teams' order, at most `maximumCards`.
    static func proposals(fromJSON json: String, source: TaskItem, sourceID: String, labels: [TaskLabel]) throws -> [Proposal] {
        let answer = try JSONDecoder().decode(Answer.self, from: Data(json.utf8))
        let teamNames = Set(teams.map { $0.name.lowercased() })
        let labelByName = Dictionary(labels.map { ($0.name.lowercased(), $0.id) }, uniquingKeysWith: { first, _ in first })
        let carried = Set(source.labelIds).filter { id in
            guard let label = labels.first(where: { $0.id == id }) else { return false }
            return !teamNames.contains(label.name.lowercased())
        }
        let order = Dictionary(uniqueKeysWithValues: teams.enumerated().map { ($1.name.lowercased(), $0) })
        let cards = answer.cards
            .map { card in Card(team: canonicalTeam(card.team), title: plainTitle(card.title), checks: card.checks) }
            .filter { !$0.title.isEmpty }
            .enumerated()
            .sorted { (order[$0.element.team.lowercased()] ?? teams.count, $0.offset) < (order[$1.element.team.lowercased()] ?? teams.count, $1.offset) }
            .map(\.element)
            .prefix(maximumCards)
        return cards.enumerated().map { index, card in
            var labelIDs = carried
            if let team = labelByName[card.team.lowercased()] { labelIDs.insert(team) }
            return Proposal(
                id: index, team: card.team, title: "[\(card.team)] \(card.title)",
                notes: notes(checks: card.checks, sourceID: sourceID, sourceTitle: source.title),
                labelIDs: labelIDs
            )
        }
    }

    /// The team as the list spells it (`fe` is `FE`); a name the list doesn't know stays as it came.
    static func canonicalTeam(_ team: String) -> String {
        let trimmed = team.trimmingCharacters(in: .whitespacesAndNewlines)
        return teams.first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }?.name ?? trimmed
    }

    /// A title without a team prefix the model added anyway (`[FE] Build…`, `FE: Build…`), on one line.
    static func plainTitle(_ title: String) -> String {
        var text = title.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if let prefix = text.firstMatch(of: /^\[[^\]]{1,12}\]\s*/) { text.removeSubrange(prefix.range) }
        for team in teams {
            for mark in ["\(team.name):", "\(team.name) -", "\(team.name) –"] where text.lowercased().hasPrefix(mark.lowercased()) {
                text.removeFirst(mark.count)
            }
        }
        return String(text.trimmingCharacters(in: .whitespaces).prefix(120))
    }

    static func notes(checks: [String], sourceID: String, sourceTitle: String) -> String {
        let items = checks
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(maximumChecks)
            .map { "- [ ] \($0)" }
        let origin = "Split from \(sourceID) \(sourceTitle)."
        return items.isEmpty ? origin : origin + "\n\n## Acceptance criteria\n" + items.joined(separator: "\n")
    }
}
