import Foundation

enum SpeechTurnChecks {
    static func run() {
        var turn = SpeechTurn()
        let first = turn.start()
        precondition(turn.handle(.tick, for: first, now: 15) == .none)
        precondition(turn.handle(.transcript(" 回到主屏 ", final: false), for: first, now: 16) == .preview("回到主屏"))
        precondition(turn.handle(.heardVoice, for: first, now: 17) == .none)
        precondition(turn.handle(.tick, for: first, now: 18.5) == .none)
        precondition(turn.handle(.transcript("回到主屏", final: false), for: first, now: 18.6) == .none)
        precondition(turn.handle(.tick, for: first, now: 19) == .endAudio)
        precondition(turn.handle(.submit, for: first, now: 19.1) == .none)
        precondition(turn.handle(.transcript("回到主屏幕", final: true), for: first, now: 19.2) == .send("回到主屏幕"))
        precondition(turn.handle(.tick, for: first, now: 21) == .none)
        precondition(turn.id == nil)

        let manual = turn.start()
        precondition(turn.handle(.transcript("昨天的指令", final: true), for: first, now: 1) == .none)
        precondition(turn.handle(.transcript("向上", final: false), for: manual, now: 1) == .preview("向上"))
        precondition(turn.handle(.submit, for: manual, now: 2) == .endAudio)
        precondition(turn.handle(.transcript("向上滑动", final: false), for: manual, now: 2.2) == .preview("向上滑动"))
        precondition(turn.handle(.tick, for: manual, now: 2.9) == .none)
        precondition(turn.handle(.tick, for: manual, now: 3) == .send("向上滑动"))
        precondition(turn.handle(.transcript("向上滑动", final: true), for: manual, now: 4) == .none)

        let interrupted: [(SpeechTurn.Event, SpeechTurn.Action)] = [
            (.cancel, .cancelled), (.error("中断"), .failed("中断"))
        ]
        for (event, expected) in interrupted {
            let id = turn.start()
            precondition(turn.handle(.transcript("未完成", final: false), for: id, now: 0) == .preview("未完成"))
            precondition(turn.handle(.submit, for: id, now: 1) == .endAudio)
            precondition(turn.handle(event, for: id, now: 1.1) == expected)
            precondition(turn.handle(.tick, for: id, now: 3) == .none)
            precondition(turn.handle(.transcript("迟到的结果", final: true), for: id, now: 4) == .none)
        }
        let silent = turn.start()
        precondition(turn.handle(.transcript("向下滑动", final: false), for: silent, now: 0) == .preview("向下滑动"))
        precondition(turn.handle(.tick, for: silent, now: 1.7) == .none)
        precondition(turn.handle(.tick, for: silent, now: 1.9) == .endAudio)
        precondition(turn.handle(.tick, for: silent, now: 3) == .send("向下滑动"))
        precondition(turn.handle(.tick, for: silent, now: 4) == .none)
        let empty = turn.start()
        precondition(turn.handle(.submit, for: empty, now: 0) == .endAudio)
        guard case .failed = turn.handle(.tick, for: empty, now: 2) else { fatalError("Empty submission") }
        let immediate = turn.start()
        precondition(turn.handle(.transcript("完成", final: true), for: immediate, now: 1) == .send("完成"))
        print("PASS dictation silence, manual send, revisions, timeout, cancellation, errors and stale events")
    }
}
