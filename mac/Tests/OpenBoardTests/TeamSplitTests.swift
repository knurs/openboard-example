import OpenBoardCore
import XCTest
@testable import OpenBoard

/// Split into Team Tasks without the model: reading its answer, and adding what the user kept.
final class TeamSplitTests: XCTestCase {
    @MainActor private func makeModel() throws -> (AppModel, TaskItem, [String: TaskLabel], Module, () -> Void) {
        let store = try ProjectStore.open(path: ":memory:")
        let project = try store.createProject(name: "Garden")
        let doing = try XCTUnwrap(store.lanes(projectId: project.id).first { $0.status == .doing })
        var labels: [String: TaskLabel] = [:]
        for name in ["FE", "QA", "MVP", "Design"] {
            labels[name] = try store.createLabel(projectId: project.id, name: name, color: "blue")
        }
        let reminders = try store.createModule(projectId: project.id, name: "Reminders", description: "")
        var source = try store.createTask(laneId: doing.id, title: "Watering reminder flow", atTop: false)
        source.priority = .high
        source.moduleId = reminders.id
        _ = try store.updateTask(task: source)
        _ = try store.setTaskLabels(taskId: source.id, labelIds: [labels["FE"]!.id, labels["MVP"]!.id])
        let suite = "OpenBoard-team-split-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let model = AppModel(store: store, storePath: ":memory:", defaults: defaults)
        model.destination = .project(project.id)
        let loaded = try XCTUnwrap(model.tasks.first { $0.id == source.id })
        return (model, loaded, labels, reminders, { defaults.removePersistentDomain(forName: suite) })
    }

    private let answer = """
    {"cards": [
      {"team": "qa", "title": "Test reminders offline", "checks": ["Works offline", " ", "Snooze lasts a day"]},
      {"team": "FE", "title": "[FE] Build the reminder screen", "checks": ["Shows the next reminder"]},
      {"team": "BE", "title": "BE: Schedule reminders", "checks": []},
      {"team": "UX", "title": "   ", "checks": ["Ignored: no title"]}
    ]}
    """

    @MainActor func testAnswerBecomesProposalsWithTheProjectsLabels() throws {
        let (model, source, labels, _, cleanup) = try makeModel()
        defer { cleanup() }
        let proposals = try TeamSplit.proposals(
            fromJSON: answer, source: source, sourceID: "PG-9", labels: model.labels(forProject: source.projectId)
        )

        // Teams' order (FE, BE before QA), team names as the list spells them, prefixes not doubled.
        XCTAssertEqual(proposals.map(\.title), ["[FE] Build the reminder screen", "[BE] Schedule reminders", "[QA] Test reminders offline"])
        // A team with a label gets it; the source's other labels (MVP) carry over, its team label (FE) doesn't.
        XCTAssertEqual(proposals[0].labelIDs, [labels["FE"]!.id, labels["MVP"]!.id])
        XCTAssertEqual(proposals[1].labelIDs, [labels["MVP"]!.id], "the project has no BE label")
        XCTAssertEqual(proposals[2].labelIDs, [labels["QA"]!.id, labels["MVP"]!.id])
        // Checks become a checklist under a line naming the source; blank ones are dropped.
        XCTAssertEqual(proposals[2].notes, """
        Split from PG-9 Watering reminder flow.

        ## Acceptance criteria
        - [ ] Works offline
        - [ ] Snooze lasts a day
        """)
        XCTAssertEqual(proposals[1].notes, "Split from PG-9 Watering reminder flow.")
        XCTAssertTrue(proposals.allSatisfy(\.isIncluded))
    }

    @MainActor func testAnswersThatCantBeReadThrow() throws {
        let source = try TaskItem.sample
        XCTAssertThrowsError(try TeamSplit.proposals(fromJSON: "not json", source: source, sourceID: "X-1", labels: []))
        XCTAssertThrowsError(try TeamSplit.proposals(fromJSON: #"{"items": []}"#, source: source, sourceID: "X-1", labels: []))
    }

    @MainActor func testAtMostSixCards() throws {
        let cards = (1...9).map { #"{"team": "FE", "title": "Card \#($0)", "checks": []}"# }.joined(separator: ",")
        let proposals = try TeamSplit.proposals(fromJSON: #"{"cards": [\#(cards)]}"#, source: try TaskItem.sample, sourceID: "X-1", labels: [])
        XCTAssertEqual(proposals.map(\.title), (1...6).map { "[FE] Card \($0)" })
    }

    @MainActor func testPromptKeepsTheItemsLanguageAndShortNotes() {
        XCTAssertTrue(TeamSplit.prompt(title: "Abonelik ekranı", notes: "Aylık ve yıllık paket, satın almayı geri yükleme.")
            .hasPrefix("Write every title and check in Turkish."))
        XCTAssertTrue(TeamSplit.prompt(title: "Watering reminder", notes: "").contains("Notes: none"))
        let long = TeamSplit.prompt(title: "Long", notes: String(repeating: "word ", count: 2000))
        XCTAssertLessThan(long.count, TeamSplit.notesLimit + 200)
    }

    @MainActor func testAddingKeepsChosenCardsWithTheSourcesModuleLaneAndPriority() throws {
        let (model, source, labels, reminders, cleanup) = try makeModel()
        defer { cleanup() }
        model.teamSplit = TeamSplitSession(sourceID: source.id)
        let proposals = try TeamSplit.proposals(
            fromJSON: answer, source: source, sourceID: "PG-9", labels: model.labels(forProject: source.projectId)
        )
        model.showTeamSplit(.success(proposals))
        XCTAssertEqual(model.teamSplit?.state, .ready)
        model.teamSplit?.proposals[1].isIncluded = false
        model.teamSplit?.proposals[2].title = "[QA] Test reminders on real devices"

        XCTAssertEqual(model.addTeamSplit(), 2)
        XCTAssertNil(model.teamSplit)
        let added = model.tasks.filter { $0.id != source.id }
        XCTAssertEqual(added.map(\.title), ["[FE] Build the reminder screen", "[QA] Test reminders on real devices"])
        XCTAssertTrue(added.allSatisfy { $0.laneId == source.laneId && $0.moduleId == reminders.id && $0.priority == .high })
        XCTAssertEqual(Set(added[1].labelIds), [labels["QA"]!.id, labels["MVP"]!.id])
    }

    @MainActor func testOneThingOpenAtATime() throws {
        let (model, source, _, _, cleanup) = try makeModel()
        defer { cleanup() }
        model.isSearching = true
        model.beginTeamSplit(for: source)
        XCTAssertFalse(model.isSearching)
        XCTAssertTrue(model.isPresentingSomething)
        model.beginNewTask()
        XCTAssertNil(model.teamSplit)
    }

    @MainActor func testFailuresSaySomethingUseful() throws {
        let (model, source, _, _, cleanup) = try makeModel()
        defer { cleanup() }
        model.teamSplit = TeamSplitSession(sourceID: source.id)
        model.showTeamSplit(.success([]))
        guard case .failed(let empty) = model.teamSplit?.state else { return XCTFail("no failure shown") }
        XCTAssertTrue(empty.contains("no cards"))
        model.showTeamSplit(.failure(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: ""))))
        XCTAssertEqual(model.teamSplit?.state, .failed("The assistant's answer couldn't be read. Try again."))
        XCTAssertEqual(model.addTeamSplit(), 0, "nothing to add from a failure")
    }
}

private extension TaskItem {
    @MainActor static var sample: TaskItem {
        get throws {
            let store = try ProjectStore.open(path: ":memory:")
            let project = try store.createProject(name: "Sample")
            let lane = try XCTUnwrap(store.lanes(projectId: project.id).first)
            return try store.createTask(laneId: lane.id, title: "Sample", atTop: false)
        }
    }
}
