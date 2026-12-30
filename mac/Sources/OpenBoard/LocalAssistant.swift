import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The assistant's model: Apple's on-device model (`SystemLanguageModel`), on macOS 26 or later with
/// Apple Intelligence turned on. It never uses Private Cloud Compute or any other server, so nothing
/// about the user's projects leaves this Mac. `TeamSplit` builds what it's asked and reads its answer.
enum LocalAssistant {
    enum Status: Equatable {
        case ready
        case unavailable(String)
    }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .ready
            case .unavailable(.deviceNotEligible):
                return .unavailable(String(localized: "This Mac can't run Apple Intelligence, which the assistant uses."))
            case .unavailable(.appleIntelligenceNotEnabled):
                return .unavailable(String(localized: "Turn on Apple Intelligence in System Settings to use the assistant."))
            case .unavailable(.modelNotReady):
                return .unavailable(String(localized: "Apple Intelligence is still getting ready. Try again in a few minutes."))
            case .unavailable:
                return .unavailable(String(localized: "Apple Intelligence isn't available right now."))
            }
        }
        #endif
        return .unavailable(String(localized: "The assistant needs macOS 26 or later with Apple Intelligence."))
    }

    static var isReady: Bool { status == .ready }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Asks the model to split a work item into team cards. Returns its answer as JSON in the shape
    /// of `TeamSplit.Answer`.
    static func splitIntoTeams(title: String, notes: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            if case .unavailable(let message) = status { throw Failure(message: message) }
            let session = LanguageModelSession(model: .default, instructions: TeamSplit.instructions)
            do {
                let response = try await session.respond(
                    to: TeamSplit.prompt(title: title, notes: notes),
                    schema: try splitSchema(),
                    options: GenerationOptions(temperature: 0.3)
                )
                return response.content.jsonString
            } catch let error as LanguageModelSession.GenerationError {
                throw Failure(message: message(for: error))
            }
        }
        #endif
        throw Failure(message: String(localized: "The assistant needs macOS 26 or later with Apple Intelligence."))
    }

    #if canImport(FoundationModels)
    @available(macOS 26, *)
    private static func splitSchema() throws -> GenerationSchema {
        let card = DynamicGenerationSchema(name: "Card", properties: [
            .init(
                name: "team", description: "The one team that does this card",
                schema: DynamicGenerationSchema(name: "Team", anyOf: TeamSplit.teams.map(\.name))
            ),
            .init(
                name: "title", description: "Short title that starts with a verb, under 60 characters, without the team",
                schema: DynamicGenerationSchema(type: String.self)
            ),
            .init(
                name: "checks", description: "Acceptance criteria this card must meet",
                schema: DynamicGenerationSchema(
                    arrayOf: DynamicGenerationSchema(type: String.self), minimumElements: 1,
                    maximumElements: TeamSplit.maximumChecks
                )
            ),
        ])
        let root = DynamicGenerationSchema(name: "Split", properties: [
            .init(name: "cards", schema: DynamicGenerationSchema(
                arrayOf: card, minimumElements: TeamSplit.minimumCards, maximumElements: TeamSplit.maximumCards
            )),
        ])
        return try GenerationSchema(root: root, dependencies: [])
    }

    @available(macOS 26, *)
    private static func message(for error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .exceededContextWindowSize:
            String(localized: "This work item is too long for the assistant. Shorten its notes and try again.")
        case .guardrailViolation, .refusal:
            String(localized: "The assistant can't help with this work item.")
        case .assetsUnavailable:
            String(localized: "Apple Intelligence is still getting ready. Try again in a few minutes.")
        default:
            String(localized: "The assistant couldn't finish. Try again.")
        }
    }
    #endif
}
