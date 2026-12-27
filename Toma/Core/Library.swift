import Foundation

/// Pinned and archived are mutually exclusive. A single versioned placement
/// also makes a concurrent pin/archive conflict resolve identically everywhere.
enum SessionPlacement: Codable, Equatable, Sendable {
    case recent, pinned(Int), archived

    var rank: Int? {
        guard case .pinned(let rank) = self else { return nil }
        return rank
    }
}

struct SessionOrganization: Equatable, Sendable {
    var name: String?
    var placement = SessionPlacement.recent
    var focusMinutes: Int?
}

struct SessionItem: Identifiable, Equatable {
    let id: UUID
    let name: String
    let entries: [Entry]
    let activeID: UUID?
    let lastUsed: Date
    let placement: SessionPlacement
    var archived: Bool { placement == .archived }
    var pinned: Bool { placement.rank != nil }
    var seconds: Int { entries.reduce(0) { $0 + $1.seconds } }
    var completed: Int { entries.reduce(0) { $0 + $1.completed } }

    /// Keep live visits out of the saved entries used by edit and delete commands.
    func currentVisit(_ timer: Session) -> Session? {
        guard !timer.idle, timer.sessionID == id, timer.id == activeID,
              !entries.contains(where: { $0.id == timer.id }) else { return nil }
        return timer
    }

    /// Detail keeps each visit whole, grouped by its local start date.
    func visitDays(current: Session?, calendar: Calendar) -> [VisitDay] {
        var groups = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
        let activeDay = current.map { calendar.startOfDay(for: $0.origin) }
        if let activeDay, groups[activeDay] == nil { groups[activeDay] = [] }
        return groups.keys.sorted(by: >).map { day in
            VisitDay(id: day, current: activeDay == day ? current : nil, entries: groups[day] ?? [])
        }
    }
}

struct VisitDay: Identifiable {
    let id: Date
    let current: Session?
    let entries: [Entry]
    var count: Int { entries.count + (current == nil ? 0 : 1) }
}

extension Model {
    /// Until the first explicit edit, the round's original unit already stores
    /// the duration chosen at creation. Never infer it from an adjusted alert.
    func focusMinutes(for item: SessionItem) -> Int {
        if !live.idle && live.sessionID == item.id { return nextRoundMinutes }
        return organization[item.id]?.focusMinutes ?? item.entries.lazy.compactMap(\.lastGoal).first ?? minutes
    }

    var library: [SessionItem] {
        var groups = Dictionary(grouping: entries, by: \.sessionID)
        if !live.idle, groups[live.sessionID] == nil { groups[live.sessionID] = [] }
        return groups.map { id, records in
            let running = !live.idle && live.sessionID == id
            let detail = organization[id] ?? SessionOrganization()
            return SessionItem(
                id: id, name: detail.name ?? (running ? live.name : records.first?.name ?? ""),
                entries: records, activeID: running ? live.id : nil,
                lastUsed: running ? live.origin : records.first?.end ?? .distantPast,
                placement: running && detail.placement == .archived ? .recent : detail.placement
            )
        }.sorted { a, b in
            if a.archived != b.archived { return !a.archived }
            if a.pinned != b.pinned { return a.pinned }
            if let x = a.placement.rank, let y = b.placement.rank, x != y { return x < y }
            if a.lastUsed != b.lastUsed { return a.lastUsed > b.lastUsed }
            return a.id.uuidString < b.id.uuidString
        }
    }
}

extension Store {
    func setFocusMinutes(_ minutes: Int, for id: UUID) {
        guard (1...180).contains(minutes), model.organization[id]?.focusMinutes != minutes,
              model.library.contains(where: { $0.id == id }) else { return }
        var edit = model
        edit.organization[id, default: SessionOrganization()].focusMinutes = minutes
        replace(edit)
    }

    func setPinned(_ id: UUID, _ value: Bool) {
        guard let item = model.library.first(where: { $0.id == id }),
              !item.archived, item.pinned != value else { return }
        var edit = model
        let first = model.library.compactMap(\.placement.rank).min() ?? 1
        edit.organization[id, default: SessionOrganization()].placement = value ? .pinned(first - 1) : .recent
        replace(edit)
    }

    func reorderPinned(_ ids: [UUID]) {
        let pins = model.library.filter(\.pinned).map(\.id)
        guard Set(pins) == Set(ids), pins.count == ids.count, pins != ids else { return }
        var edit = model
        for (index, id) in ids.enumerated() {
            edit.organization[id, default: SessionOrganization()].placement = .pinned(index)
        }
        replace(edit)
    }

    func setArchived(_ id: UUID, _ value: Bool) {
        guard let item = model.library.first(where: { $0.id == id }), item.archived != value else { return }
        var edit = model
        if value && !edit.live.idle && edit.live.sessionID == id { edit.endSession() }
        if edit.entries.contains(where: { $0.sessionID == id }) {
            edit.organization[id, default: SessionOrganization()].placement = value ? .archived : .recent
        }
        replace(edit)
    }

    func renameSession(_ id: UUID, to name: String) {
        let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !title.isEmpty, let item = model.library.first(where: { $0.id == id }), item.name != title else { return }
        var edit = model
        edit.organization[id, default: SessionOrganization()].name = title
        for index in edit.entries.indices where edit.entries[index].sessionID == id {
            edit.entries[index].name = title
        }
        if edit.live.sessionID == id { edit.live.name = title }
        replace(edit)
    }
}
