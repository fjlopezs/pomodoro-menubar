import AppKit
import ServiceManagement
import UserNotifications

enum Keys {
    static let pomodoroMin = "pomodoroMinutes"
    static let shortMin = "shortBreakMinutes"
    static let longMin = "longBreakMinutes"
    static let longEvery = "longBreakEvery"
    static let completed = "completedPomodoros"
    static let sound = "endSound"
    static let ticking = "ticking"
    static let windSounds = "windSounds"
    static let autoBreak = "autoStartBreak"
    static let autoPomodoro = "autoStartPomodoro"
    static let showTime = "showTimeInMenuBar"
}

private let bellSound = "Campana (Tomighty)"

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let defaults = UserDefaults.standard
    private var sounds: SoundEngine!
    private var timer: Timer?
    private var state: TimerState = .idle

    private var completed: Int {
        get { defaults.integer(forKey: Keys.completed) }
        set { defaults.set(newValue, forKey: Keys.completed) }
    }

    private var settings: Settings {
        Settings(pomodoroMin: defaults.integer(forKey: Keys.pomodoroMin),
                 shortMin: defaults.integer(forKey: Keys.shortMin),
                 longMin: defaults.integer(forKey: Keys.longMin),
                 longEvery: defaults.integer(forKey: Keys.longEvery),
                 autoBreak: defaults.bool(forKey: Keys.autoBreak),
                 autoPomodoro: defaults.bool(forKey: Keys.autoPomodoro))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single instance: quit if another copy is already running.
        let me = NSRunningApplication.current
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .contains(where: { $0.processIdentifier != me.processIdentifier }) {
            NSApp.terminate(nil)
            return
        }

        // `--enable-login-item`: register as a login item (used by install.sh).
        if CommandLine.arguments.contains("--enable-login-item"), SMAppService.mainApp.status != .enabled {
            do {
                try SMAppService.mainApp.register()
                NSLog("Pomodoro: login item registered")
            } catch {
                NSLog("Pomodoro: login item registration failed: \(error)")
            }
        }
        NSLog("Pomodoro: login item status = \(SMAppService.mainApp.status.rawValue)")

        defaults.register(defaults: [
            Keys.pomodoroMin: 25, Keys.shortMin: 5, Keys.longMin: 15, Keys.longEvery: 4,
            Keys.sound: bellSound, Keys.ticking: true, Keys.windSounds: true,
            Keys.autoBreak: true, Keys.autoPomodoro: false, Keys.showTime: true,
        ])
        sounds = SoundEngine()

        if let button = statusItem.button {
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.imagePosition = .imageLeading
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }

        refreshStatusItem()
    }

    // MARK: State machine driver

    private func send(_ event: Event) {
        let (next, effects) = PomodoroMachine.transition(state, event, completed: completed,
                                                         settings: settings, now: Date())
        state = next
        effects.forEach(perform)
        syncClock()
        refreshStatusItem()
    }

    private func perform(_ effect: Effect) {
        switch effect {
        case let .play(kind, delay):
            switch kind {
            case .wind, .rewind:
                if defaults.bool(forKey: Keys.windSounds) { sounds.play(kind, after: delay) }
            case .ring:
                playEndSound()
            }
        case let .startTicking(delay):
            if defaults.bool(forKey: Keys.ticking) { sounds.startTicking(after: delay) }
        case .stopTicking:
            sounds.stopTicking()
        case let .setCompleted(n):
            completed = n
        case let .notify(title, body):
            notify(title, body)
        }
    }

    /// The UI clock only runs while the machine is in a running state.
    private func syncClock() {
        if state == .idle {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common) // keeps ticking while the menu is open
            timer = t
        }
    }

    private func tick() {
        if case let .running(_, endsAt, _) = state, endsAt <= Date() {
            send(.expire)
        } else {
            refreshStatusItem()
        }
    }

    private var remaining: TimeInterval {
        guard case let .running(_, endsAt, total) = state else { return 0 }
        return min(total, max(0, endsAt.timeIntervalSinceNow))
    }

    // MARK: Status item

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }
        let time = defaults.bool(forKey: Keys.showTime) ? " " + format(remaining) : ""
        switch state {
        case .idle:
            button.image = symbol("timer")
            button.title = ""
            button.toolTip = "Pomodoro"
        case let .running(phase, _, total):
            button.image = phase == .pomodoro ? pieImage(fraction: remaining / total) : symbol("cup.and.saucer.fill")
            button.title = time
            button.toolTip = "\(phase.title): \(format(remaining))"
        }
    }

    private func format(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private func symbol(_ name: String) -> NSImage? {
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "Pomodoro")
        img?.isTemplate = true
        return img
    }

    /// Circle with a pie slice that shrinks as time runs out.
    private func pieImage(fraction: Double) -> NSImage {
        let f = min(max(fraction, 0), 1)
        let img = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let ring = rect.insetBy(dx: 1.5, dy: 1.5)
            let outline = NSBezierPath(ovalIn: ring)
            outline.lineWidth = 1.5
            NSColor.black.setStroke()
            outline.stroke()

            let center = NSPoint(x: rect.midX, y: rect.midY)
            let pie = NSBezierPath()
            pie.move(to: center)
            pie.appendArc(withCenter: center, radius: ring.width / 2 - 2,
                          startAngle: 90, endAngle: 90 - 360 * f, clockwise: true)
            pie.close()
            NSColor.black.setFill()
            pie.fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        switch state {
        case .idle:
            menu.addItem(disabled("Listo para empezar"))
            menu.addItem(.separator())
            menu.addItem(item("Empezar pomodoro", #selector(startPomodoro), key: "p"))
        case let .running(phase, _, _):
            menu.addItem(disabled("\(phase.title) — \(format(remaining)) restantes"))
            menu.addItem(.separator())
            menu.addItem(item("Reiniciar \(phase.title.lowercased())", #selector(restartAction), key: "r"))
            menu.addItem(item(phase == .pomodoro ? "Interrumpir pomodoro" : "Terminar descanso",
                              #selector(stopAction), key: "s"))
            if phase != .pomodoro {
                menu.addItem(item("Empezar pomodoro", #selector(startPomodoro), key: "p"))
            }
        }
        menu.addItem(item("Descanso corto", #selector(startShortBreak), key: "b"))
        menu.addItem(item("Descanso largo", #selector(startLongBreak), key: "l"))
        menu.addItem(.separator())

        let every = defaults.integer(forKey: Keys.longEvery)
        let dots = (0..<every).map { $0 < completed ? "●" : "○" }.joined(separator: " ")
        menu.addItem(disabled("Pomodoros: \(dots)  (\(completed)/\(every))"))
        menu.addItem(item("Reiniciar contador", #selector(resetCount), key: ""))
        menu.addItem(.separator())

        let prefs = NSMenuItem(title: "Preferencias", action: nil, keyEquivalent: "")
        prefs.submenu = preferencesMenu()
        menu.addItem(prefs)
        menu.addItem(.separator())
        menu.addItem(item("Salir", #selector(quit), key: "q"))
    }

    private func preferencesMenu() -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        m.addItem(choiceItem("Duración pomodoro", key: Keys.pomodoroMin, values: [15, 20, 25, 30, 45, 50, 60], unit: "min"))
        m.addItem(choiceItem("Descanso corto", key: Keys.shortMin, values: [3, 5, 10], unit: "min"))
        m.addItem(choiceItem("Descanso largo", key: Keys.longMin, values: [10, 15, 20, 30], unit: "min"))
        m.addItem(choiceItem("Descanso largo cada", key: Keys.longEvery, values: [2, 3, 4, 5, 6], unit: "pomodoros"))
        m.addItem(.separator())

        m.addItem(toggle("Tic-tac mientras corre", key: Keys.ticking))
        m.addItem(toggle("Sonido de cuerda al empezar / reiniciar", key: Keys.windSounds))
        let soundItem = NSMenuItem(title: "Sonido al terminar", action: nil, keyEquivalent: "")
        let soundMenu = NSMenu()
        let current = defaults.string(forKey: Keys.sound) ?? ""
        for name in [bellSound, "Glass", "Ping", "Hero", "Submarine", "Ninguno"] {
            let i = item(name, #selector(pickSound(_:)), key: "")
            i.representedObject = name
            i.state = name == current ? .on : .off
            soundMenu.addItem(i)
        }
        soundItem.submenu = soundMenu
        m.addItem(soundItem)
        m.addItem(.separator())

        m.addItem(toggle("Empezar descanso automáticamente", key: Keys.autoBreak))
        m.addItem(toggle("Empezar pomodoro tras el descanso", key: Keys.autoPomodoro))
        m.addItem(toggle("Mostrar tiempo en la barra", key: Keys.showTime))
        m.addItem(.separator())

        let login = item("Abrir al iniciar sesión", #selector(toggleLogin), key: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        return m
    }

    private func item(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.isEnabled = false
        return i
    }

    private func toggle(_ title: String, key: String) -> NSMenuItem {
        let i = item(title, #selector(toggleBool(_:)), key: "")
        i.representedObject = key
        i.state = defaults.bool(forKey: key) ? .on : .off
        return i
    }

    private func choiceItem(_ title: String, key: String, values: [Int], unit: String) -> NSMenuItem {
        let current = defaults.integer(forKey: key)
        let parent = NSMenuItem(title: "\(title): \(current) \(unit)", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for v in values {
            let i = item("\(v) \(unit)", #selector(pickValue(_:)), key: "")
            i.representedObject = [key: v]
            i.state = v == current ? .on : .off
            sub.addItem(i)
        }
        parent.submenu = sub
        return parent
    }

    // MARK: Actions

    @objc private func startPomodoro() { send(.start(.pomodoro)) }
    @objc private func startShortBreak() { send(.start(.shortBreak)) }
    @objc private func startLongBreak() { send(.start(.longBreak)) }
    @objc private func restartAction() { send(.restart) }
    @objc private func stopAction() { send(.stop) }
    @objc private func resetCount() { send(.resetCount) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleBool(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let on = !defaults.bool(forKey: key)
        defaults.set(on, forKey: key)
        if key == Keys.ticking, state != .idle {
            on ? sounds.startTicking() : sounds.stopTicking()
        }
        refreshStatusItem()
    }

    @objc private func pickValue(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String: Int], let (k, v) = pair.first else { return }
        defaults.set(v, forKey: k)
    }

    @objc private func pickSound(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        defaults.set(name, forKey: Keys.sound)
        playEndSound()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    // MARK: Feedback

    private func playEndSound() {
        let name = defaults.string(forKey: Keys.sound) ?? bellSound
        switch name {
        case bellSound: sounds.play(.ring)
        case "Ninguno": break
        default:
            // Unknown names (e.g. older labels) fall back to the bell
            if let s = NSSound(named: NSSound.Name(name)) { s.play() } else { sounds.play(.ring) }
        }
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}

// MARK: - Entry point

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
