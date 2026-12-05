import Foundation

/// Thread-safe holder, saved to the shared settings (JSON) off the main thread.
final class Personalizer {
    static let shared = Personalizer()
    private let lock = NSLock()
    private var model: PersonalModel?
    private var dirty = 0
    private let key = "personalModel"

    private func load() -> PersonalModel {
        if let m = model { return m }
        var m = PersonalModel()
        if let d = SharedStore.shared.defaults.data(forKey: key), let saved = try? JSONDecoder().decode(PersonalModel.self, from: d) { m = saved }
        model = m
        return m
    }

    func read<T>(_ f: (PersonalModel) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return f(load())
    }

    func update(_ f: (inout PersonalModel) -> Void) {
        lock.lock()
        var m = load()
        f(&m)
        model = m
        dirty += 1
        let save = dirty >= 10
        lock.unlock()
        if save { flush() }
    }

    func flush() {
        lock.lock()
        let m = model
        dirty = 0
        lock.unlock()
        if let m = m, let d = try? JSONEncoder().encode(m) { SharedStore.shared.defaults.set(d, forKey: key) }
    }

    /// Forget everything learned (Settings > Personalized Corrections > Reset).
    func reset() {
        lock.lock(); model = PersonalModel(); dirty = 0; lock.unlock()
        SharedStore.shared.defaults.removeObject(forKey: key)
    }

    /// Called when the keyboard appears: the app may have reset it.
    func reload() { lock.lock(); if dirty == 0 { model = nil }; lock.unlock() }
}
