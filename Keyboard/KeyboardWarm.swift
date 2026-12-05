import Foundation

/// Keyboard side of the warm voice session. The HelloHex app keeps a background audio session open
/// (UIBackgroundModes audio) and records / transcribes (Whisper) when this client says so.
/// Everything travels as payload-free Darwin notifications, so it works with or without an App Group.
/// Created lazily on the first warm-mic use; never at keyboard launch.
final class KeyboardWarm {
    var onStarted: (() -> Void)?
    var onLevel: ((Double) -> Void)?
    var onResult: (() -> Void)?
    var onEmpty: (() -> Void)?
    var onFailed: (() -> Void)?
    var onCold: (() -> Void)?

    private var listener: WarmListener?
    private var pongWaiter: ((Bool) -> Void)?

    private func attach() {
        guard listener == nil else { return }
        var h: [String: () -> Void] = [
            "pong": { [weak self] in self?.gotPong() },
            "ready": { [weak self] in self?.gotPong() },
            "started": { [weak self] in self?.onStarted?() },
            "result": { [weak self] in self?.onResult?() },
            "empty": { [weak self] in self?.onEmpty?() },
            "failed": { [weak self] in self?.onFailed?() },
            "cold": { [weak self] in self?.onCold?() },
        ]
        for i in 0..<WarmBridge.levelSteps {
            let key = "level\(i)"
            h[key] = { [weak self] in
                if let l = WarmBridge.level(from: key) { self?.onLevel?(l) }
            }
        }
        listener = WarmListener(h)
    }

    private func gotPong() {
        guard let w = pongWaiter else { return }
        pongWaiter = nil
        w(true)
    }

    /// Is the app's warm session alive? Answers within ~0.5 s.
    func ping(_ done: @escaping (Bool) -> Void) {
        attach()
        pongWaiter = done
        WarmBridge.post("ping")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, let w = self.pongWaiter else { return }
            self.pongWaiter = nil
            w(false)
        }
    }

    func start() { attach(); WarmBridge.post("start") }
    func stop() { WarmBridge.post("stop") }
    func cancel() { WarmBridge.post("cancel") }

    func release() {
        listener?.stop()
        listener = nil
        pongWaiter = nil
    }
}
