import Foundation

/// One Freefall v1 wire envelope: `{"type","id","session","ts","data"}`.
public struct Envelope: Codable, Equatable, Sendable {
    public var type: String
    public var id: String
    public var session: String?
    public var ts: Double
    public var data: JSONValue

    public init(type: String,
                data: JSONValue = [:],
                session: String? = nil,
                id: String = UUID().uuidString.lowercased(),
                ts: Double = Date().timeIntervalSince1970) {
        self.type = type
        self.id = id
        self.session = session
        self.ts = ts
        self.data = data
    }
}

/// Event names used by the iOS client. Values are taken verbatim from
/// `protocol/freefall-protocol.v1.json` in walidboulanouar/freefall.
enum FF {
    static let sessionCreate = "session.create"
    static let sessionCreated = "session.created"
    static let clientState = "client.state"
    static let inputText = "input.text.append"
    static let inputAudioEnd = "input.audio.end"
    static let inputEscape = "input.escape"
    static let liveStart = "live.start"
    static let liveStop = "live.stop"
    static let liveState = "live.state"
    static let liveTranscript = "live.transcript"
    static let liveActivity = "live.activity"
    static let confirmRequest = "confirm.request"
    static let confirmReply = "confirm.reply"
    static let computerCommands = "computer.commands"
    static let computerResults = "computer.command.results"
    static let say = "say"
    static let taskUpdated = "task.updated"
    static let frameMeta = "media.frame.meta"
    static let inkDraw = "ink.draw"
    static let error = "error"
}
