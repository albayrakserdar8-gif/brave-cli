import Foundation

/// Cooperative tab ownership, independent of the browser's visual groups. The empty
/// name is the original CLI and is the only mode with access to personal tabs.
struct TabOwners {
    static func valid(_ name: String) -> Bool {
        name.isEmpty || name.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9_-]{0,31}/#) != nil
    }

    private var names: [Int: String] = [:]
    var active = ""
    private var defaults: [String: Int] = [:]
    private var lost = Set<String>()

    var current: Int? {
        get { defaults[active] }
        set { defaults[active] = newValue }
    }
    var defaultLost: Bool {
        get { lost.contains(active) }
        set { if newValue { lost.insert(active) } else { lost.remove(active) } }
    }

    func permits(_ id: Int) -> Bool { (names[id] ?? "") == active }

    mutating func add(_ id: Int) {
        if !active.isEmpty { names[id] = active }
    }

    mutating func release(_ id: Int) {
        names[id] = nil
        if current == id { current = nil; defaultLost = true }
    }

    mutating func retain(_ live: Set<Int>) {
        names = names.filter { live.contains($0.key) }
        for (key, id) in defaults where !live.contains(id) {
            defaults[key] = nil
            lost.insert(key)
        }
    }

    func saved(_ opened: Set<Int>) -> [String: String] {
        Dictionary(uniqueKeysWithValues: names.compactMap { opened.contains($0.key) ? (String($0.key), $0.value) : nil })
    }

    mutating func restore(_ saved: [String: String], opened: Set<Int>) {
        for (key, name) in saved {
            if let id = Int(key), opened.contains(id), Self.valid(name) { names[id] = name }
        }
    }
}
