import Foundation

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var app = ""
    var raw = ""
    var text = ""
    var style = ""
}

@MainActor final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = []
    private let url: URL

    init(url: URL = Paths.history) {
        self.url = url
        if let data = try? Data(contentsOf: url) { entries = (try? JSONDecoder().decode([HistoryEntry].self, from: data)) ?? [] }
    }

    func add(_ entry: HistoryEntry, days: Int) {
        entries.insert(entry, at: 0)
        prune(days: days, force: true)
    }

    /// Zero days means keep everything.
    func prune(days: Int, now: Date = Date(), force: Bool = false) {
        let kept = days == 0 ? entries : entries.filter { now.timeIntervalSince($0.date) < Double(days) * 86400 }
        guard force || kept.count != entries.count else { return }
        entries = kept
        save()
    }

    func delete(_ id: UUID) { entries.removeAll { $0.id == id }; save() }
    func clear() { entries = []; try? FileManager.default.removeItem(at: url) }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { try? Paths.writePrivate(data, to: url) }
    }
}
