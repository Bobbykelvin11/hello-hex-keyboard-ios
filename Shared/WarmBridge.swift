import Foundation

/// Payload-free Darwin notifications between the keyboard and the HelloHex app.
/// They work with or without an App Group, so a "warm" background recording session in the app
/// can be started and stopped from the keyboard button without ever leaving the keyboard.
enum WarmBridge {
    static let prefix = "com.bobbymedia.hellohex.warm."
    static func name(_ s: String) -> String { prefix + s }
    static let levelSteps = 8

    static func post(_ signal: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name(signal) as CFString), nil, nil, true)
    }

    static func postLevel(_ level: Double) {
        let i = max(0, min(levelSteps - 1, Int(max(0, min(1, level)) * Double(levelSteps) - 0.001)))
        post("level\(i)")
    }

    /// Level 0...1 from "levelN".
    static func level(from signal: String) -> Double? {
        guard signal.hasPrefix("level"), let i = Int(signal.dropFirst(5)) else { return nil }
        return Double(i + 1) / Double(levelSteps)
    }
}

/// Listens for Darwin notifications (signal names without the prefix). Handlers run on the main queue.
final class WarmListener {
    private var handlers: [String: () -> Void] = [:]
    private var active = true

    init(_ handlers: [String: () -> Void]) {
        self.handlers = handlers
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let me = Unmanaged.passUnretained(self).toOpaque()
        for key in handlers.keys {
            CFNotificationCenterAddObserver(center, me, { _, observer, name, _, _ in
                guard let observer = observer, let name = name else { return }
                let listener = Unmanaged<WarmListener>.fromOpaque(observer).takeUnretainedValue()
                let full = name.rawValue as String
                DispatchQueue.main.async { listener.fire(full) }
            }, WarmBridge.name(key) as CFString, nil, .deliverImmediately)
        }
    }

    private func fire(_ full: String) {
        guard active else { return }
        let key = String(full.dropFirst(WarmBridge.prefix.count))
        handlers[key]?()
    }

    func stop() {
        active = false
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque())
    }

    deinit { stop() }
}
