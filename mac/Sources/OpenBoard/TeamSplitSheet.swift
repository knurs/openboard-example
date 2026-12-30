import OpenBoardCore
import SwiftUI

/// Split into Team Tasks: the assistant's cards for one work item, each one kept or left out and its
/// title editable, then added together. It reads `model.teamSplit` itself, so it follows the session
/// from Thinking to the proposals without the sheet opening again.
struct TeamSplitSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var session: TeamSplitSession? { model.teamSplit }

    private var keptCount: Int {
        session?.proposals.filter(\.isIncluded).count ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Group {
                switch session?.state {
                case .ready: proposalList
                case .failed(let message): failure(message)
                default: thinking
                }
            }
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .top)
            Divider()
            footer
        }
        .padding(20)
        .frame(width: 640)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 4) {
                Text("Split into Team Tasks")
                    .font(.headline)
                if let source = model.teamSplitSource {
                    HStack(spacing: 6) {
                        Text(model.identifier(of: source))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(source.title)
                            .lineLimit(1)
                    }
                    .font(.callout)
                }
            }
        }
    }

    private var thinking: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("Thinking on this Mac…")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failure(_ message: String) -> some View {
        ContentUnavailableView {
            Label("No Suggestions", systemImage: "sparkles")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") { model.retryTeamSplit() }
                .glassButton()
                .disabled(!LocalAssistant.isReady)
        }
    }

    private var proposalList: some View {
        let labels = model.teamSplitSource.map { model.labels(forProject: $0.projectId) } ?? []
        return ScrollView {
            VStack(spacing: 8) {
                ForEach(session?.proposals ?? []) { proposal in
                    ProposalRow(proposal: binding(for: proposal.id), labels: labels)
                }
            }
        }
        .scrollIndicators(.never)
    }

    private func binding(for id: Int) -> Binding<TeamSplit.Proposal> {
        Binding(
            get: { model.teamSplit?.proposals.first { $0.id == id } ?? TeamSplit.Proposal(id: id, team: "", title: "", notes: "", labelIDs: []) },
            set: { edited in
                guard let index = model.teamSplit?.proposals.firstIndex(where: { $0.id == id }) else { return }
                model.teamSplit?.proposals[index] = edited
            }
        )
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Label("Runs on this Mac. Nothing is sent anywhere.", systemImage: "lock.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", role: .cancel) { close() }
                .keyboardShortcut(.cancelAction)
                .glassButton()
            if session?.state == .ready {
                Button("Try Again") { model.retryTeamSplit() }
                    .glassButton()
            }
            Button(keptCount == 1 ? "Add 1 Work Item" : "Add \(keptCount) Work Items") {
                model.addTeamSplit()
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .glassButton(prominent: true)
            .disabled(session?.state != .ready || keptCount == 0)
        }
    }

    private func close() {
        model.closeTeamSplit()
        dismiss()
    }
}

/// One proposed card: kept or not, its team's label, an editable title, and its checks.
private struct ProposalRow: View {
    @Binding var proposal: TeamSplit.Proposal
    let labels: [TaskLabel]

    private var checks: [String] {
        proposal.notes.split(separator: "\n").compactMap { line in
            line.hasPrefix("- [ ] ") ? String(line.dropFirst(6)) : nil
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("Include", isOn: $proposal.isIncluded)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if let label = labels.first(where: { $0.name.caseInsensitiveCompare(proposal.team) == .orderedSame }) {
                        LabelChip(label: label)
                    } else {
                        Chip { Text(proposal.team).foregroundStyle(.secondary) }
                    }
                    TextField("Title", text: $proposal.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                }
                if !checks.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(checks, id: \.self) { check in
                            Label(check, systemImage: "square")
                                .labelStyle(CheckLabelStyle())
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Board.cardCorner, style: .continuous).fill(.quaternary.opacity(0.35)))
        .opacity(proposal.isIncluded ? 1 : 0.5)
    }
}

private struct CheckLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.font(.system(size: 10)).foregroundStyle(.tertiary)
            configuration.title
        }
    }
}
