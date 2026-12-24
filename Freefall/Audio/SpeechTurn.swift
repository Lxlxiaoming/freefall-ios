import Foundation

/// One dictation at a time. Every asynchronous event belongs to its original turn.
struct SpeechTurn {
    enum Event {
        case heardVoice, transcript(String, final: Bool), tick, submit, cancel, error(String)
    }
    enum Action: Equatable {
        case none, preview(String), endAudio, send(String), cancelled, failed(String)
    }

    private(set) var id: UUID?
    private(set) var partial = ""
    private var lastActivity: TimeInterval = 0
    private var endingAt: TimeInterval?

    mutating func start() -> UUID {
        let token = UUID()
        self = SpeechTurn()
        id = token
        return token
    }

    mutating func handle(_ event: Event, for token: UUID, now: TimeInterval) -> Action {
        guard token == id else { return .none }
        switch event {
        case .cancel:
            return finish(.cancelled)
        case .error(let message):
            return finish(.failed(message))
        case .transcript(let raw, let final):
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if final { return deliver(text) }
            guard !text.isEmpty, text != partial else { return .none }
            partial = text
            lastActivity = now
            return .preview(text)
        case .heardVoice:
            lastActivity = now
            return .none
        case .tick:
            // After endAudio(), allow the recognizer to revise the last words once.
            if let end = endingAt {
                return now - end >= 1.0 ? deliver(partial) : .none
            }
            guard !partial.isEmpty, now - lastActivity >= 1.8 else { return .none }
            fallthrough
        case .submit:
            guard endingAt == nil else { return .none }
            endingAt = now
            return .endAudio
        }
    }

    private mutating func deliver(_ text: String) -> Action {
        finish(text.isEmpty ? .failed("没有听清，请重新说一遍。") : .send(text))
    }

    private mutating func finish(_ action: Action) -> Action {
        id = nil
        partial = ""
        return action
    }
}
