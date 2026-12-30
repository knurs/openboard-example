import Foundation
import OpenBoardCore

/// Split into Team Tasks, open in a sheet: the item being split, and what the assistant proposed.
struct TeamSplitSession: Identifiable, Equatable {
    enum State: Equatable {
        case thinking
        case ready
        case failed(String)
    }

    /// Stays the same when the user tries again, so the sheet stays open.
    let id = UUID()
    /// Changes on every try, so an answer to an earlier try is dropped.
    var run = UUID()
    let sourceID: String
    var state: State = .thinking
    var proposals: [TeamSplit.Proposal] = []
}

extension AppModel {
    /// The work item the open split is for, while it still exists.
    var teamSplitSource: TaskItem? {
        teamSplit.flatMap { session in tasks.first { $0.id == session.sourceID } }
    }

    /// Opens Split into Team Tasks for `task` and asks the on-device model. The sheet shows the
    /// proposals when they come; nothing is added until `addTeamSplit()`.
    func beginTeamSplit(for task: TaskItem) {
        teamSplitWork?.cancel()
        var session = teamSplit?.sourceID == task.id ? teamSplit ?? TeamSplitSession(sourceID: task.id) : TeamSplitSession(sourceID: task.id)
        session.run = UUID()
        session.state = .thinking
        session.proposals = []
        teamSplit = session
        guard LocalAssistant.isReady else {
            if case .unavailable(let message) = LocalAssistant.status { teamSplit?.state = .failed(message) }
            return
        }
        let identifier = identifier(of: task)
        let labels = labels(forProject: task.projectId)
        teamSplitWork = Task { [weak self] in
            let outcome: Result<[TeamSplit.Proposal], Error>
            do {
                let json = try await LocalAssistant.splitIntoTeams(title: task.title, notes: task.notes)
                outcome = .success(try TeamSplit.proposals(fromJSON: json, source: task, sourceID: identifier, labels: labels))
            } catch is CancellationError {
                return
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled, self.teamSplit?.run == session.run else { return }
            self.showTeamSplit(outcome)
        }
    }

    /// Shows what the model returned, or why it didn't. Separate from `beginTeamSplit` so the
    /// snapshot runner can show proposals without running the model.
    func showTeamSplit(_ outcome: Result<[TeamSplit.Proposal], Error>) {
        switch outcome {
        case .success(let proposals) where !proposals.isEmpty:
            teamSplit?.proposals = proposals
            teamSplit?.state = .ready
        case .success:
            teamSplit?.state = .failed(String(localized: "The assistant had no cards to suggest. Add a few words to the notes and try again."))
        case .failure(let error as LocalAssistant.Failure):
            teamSplit?.state = .failed(error.message)
        case .failure(is DecodingError):
            teamSplit?.state = .failed(String(localized: "The assistant's answer couldn't be read. Try again."))
        case .failure(let error):
            teamSplit?.state = .failed(error.localizedDescription)
        }
    }

    /// Asks again for the same work item.
    func retryTeamSplit() {
        if let task = teamSplitSource { beginTeamSplit(for: task) }
    }

    func closeTeamSplit() {
        teamSplitWork?.cancel()
        teamSplitWork = nil
        teamSplit = nil
    }

    /// Adds the proposals the user kept, in the order shown, to the source item's lane (a To Do lane
    /// when the source is done), with its module and priority. Returns how many were added.
    @discardableResult
    func addTeamSplit() -> Int {
        guard let session = teamSplit, let source = teamSplitSource else { return 0 }
        let lanes = lanes(forProject: source.projectId)
        let lane = source.status == .done ? lanes.first { $0.status == .todo } ?? lanes.first : lanes.first { $0.id == source.laneId }
        guard let lane else { return 0 }
        let kept = session.proposals.filter(\.isIncluded)
        // New items can go on top of a lane; then add the last first, so they read top to bottom as shown.
        var added = 0
        for proposal in newTasksGoOnTop ? kept.reversed() : kept {
            let title = proposal.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            var draft = TaskDraft(projectID: source.projectId, laneID: lane.id)
            draft.title = title
            draft.notes = proposal.notes
            draft.priority = source.priority
            draft.moduleID = source.moduleId
            draft.labelIDs = proposal.labelIDs
            if create(draft) { added += 1 } else { break }
        }
        closeTeamSplit()
        return added
    }
}
