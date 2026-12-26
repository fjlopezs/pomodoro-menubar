import Foundation

enum Phase: String {
    case pomodoro, shortBreak, longBreak

    var title: String {
        switch self {
        case .pomodoro: return "Pomodoro"
        case .shortBreak: return "Descanso corto"
        case .longBreak: return "Descanso largo"
        }
    }
}

enum TimerState: Equatable {
    case idle
    case running(Phase, endsAt: Date, total: TimeInterval)

    var phase: Phase? {
        if case let .running(p, _, _) = self { return p }
        return nil
    }
}

enum Event {
    case start(Phase)   // wind the timer for a phase
    case restart        // rewind and wind again the current phase
    case stop           // rewind to zero
    case expire         // the timer reached zero
    case resetCount     // reset completed pomodoros
}

enum SoundKind {
    case wind, rewind, ring

    var duration: TimeInterval {
        switch self {
        // Lengths of crank.wav (also reversed for rewind) and deskbell.wav
        case .wind: return 0.53
        case .rewind: return 0.53
        case .ring: return 1.27
        }
    }
}

enum Effect: Equatable {
    case play(SoundKind, after: TimeInterval)
    case startTicking(after: TimeInterval)
    case stopTicking
    case setCompleted(Int)
    case notify(title: String, body: String)
}

struct Settings {
    var pomodoroMin: Int
    var shortMin: Int
    var longMin: Int
    var longEvery: Int
    var autoBreak: Bool
    var autoPomodoro: Bool

    func seconds(_ phase: Phase) -> TimeInterval {
        switch phase {
        case .pomodoro: return TimeInterval(pomodoroMin * 60)
        case .shortBreak: return TimeInterval(shortMin * 60)
        case .longBreak: return TimeInterval(longMin * 60)
        }
    }
}

/// Pure transition function: (state, event) -> (new state, side effects).
enum PomodoroMachine {
    static func transition(_ state: TimerState, _ event: Event, completed: Int,
                           settings: Settings, now: Date) -> (TimerState, [Effect]) {
        func running(_ p: Phase, delay: TimeInterval = 0) -> TimerState {
            let total = settings.seconds(p)
            return .running(p, endsAt: now.addingTimeInterval(total + delay), total: total)
        }

        switch (state, event) {
        case let (_, .start(p)):
            let wind = SoundKind.wind.duration
            return (running(p), [.stopTicking, .play(.wind, after: 0), .startTicking(after: wind)])

        case let (.running(p, _, _), .restart):
            let rewind = SoundKind.rewind.duration, wind = SoundKind.wind.duration
            return (running(p), [.stopTicking, .play(.rewind, after: 0),
                                 .play(.wind, after: rewind), .startTicking(after: rewind + wind)])

        case (.running, .stop):
            return (.idle, [.stopTicking, .play(.rewind, after: 0)])

        case (_, .resetCount):
            return (state, [.setCompleted(0), .play(.rewind, after: 0)])

        case let (.running(p, _, _), .expire):
            var fx: [Effect] = [.stopTicking, .play(.ring, after: 0)]
            let ring = SoundKind.ring.duration
            switch p {
            case .pomodoro:
                let done = completed + 1
                let next: Phase = done >= settings.longEvery ? .longBreak : .shortBreak
                fx += [.setCompleted(done),
                       .notify(title: "🍅 Pomodoro terminado", body: "Es hora de un \(next.title.lowercased()).")]
                guard settings.autoBreak else { return (.idle, fx) }
                return (running(next), fx + [.startTicking(after: ring)])
            case .shortBreak, .longBreak:
                if p == .longBreak { fx.append(.setCompleted(0)) }
                fx.append(.notify(title: "☕️ Descanso terminado", body: "A trabajar: empieza otro pomodoro."))
                guard settings.autoPomodoro else { return (.idle, fx) }
                return (running(.pomodoro), fx + [.startTicking(after: ring)])
            }

        case (.idle, .restart), (.idle, .stop), (.idle, .expire):
            return (state, [])
        }
    }
}
