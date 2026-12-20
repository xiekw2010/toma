import Foundation

/// A change made after observing another one always has a higher revision.
/// Concurrent updates get the same ordering on every device, even offline.
struct Revision: Codable, Equatable, Comparable, Sendable {
    var date: Date
    var tie: String
    static let initial = Revision(date: Date(timeIntervalSince1970: 0), tie: "")
    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.date == rhs.date ? lhs.tie < rhs.tie : lhs.date < rhs.date
    }
    func next(_ now: Date) -> Revision {
        let nextTick = Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate + 0.001)
        return Revision(date: max(now, nextTick), tie: UUID().uuidString)
    }
}

struct Versioned<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    let value: Value
    let revision: Revision
    func newer(_ other: Self) -> Self { revision < other.revision ? other : self }
}

/// Only user data crosses devices. A nil completed value is an end marker
/// for a discarded/empty Session. It prevents a stale device from reopening it.
struct Archive: Codable, Equatable, Sendable {
    private(set) var version = 1
    // The latest start owns the slot, even after it ends. Pauses and other
    // edits order changes within that Session only. They never claim the slot.
    private(set) var slot = Revision.initial
    // Keep the high-water mark even when an edit is for a superseded Session.
    // An absent value is valid for snapshots written before this field existed.
    private var lastSessionEdit: Revision?
    private(set) var active: Versioned<Session>?
    private(set) var finished: [String: Versioned<Entry?>] = [:]
    private(set) var minutes = Versioned(value: 25, revision: .initial)
    private(set) var remind = Versioned(value: true, revision: .initial)
    var history: [Entry] {
        finished.values.compactMap(\.value).sorted {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date
        }
    }

    mutating func update(from old: Model, to new: Model, now: Date = .now) {
        if new.minutes != old.minutes {
            minutes = Versioned(value: new.minutes, revision: minutes.revision.next(now))
        }
        if new.remind != old.remind {
            remind = Versioned(value: new.remind, revision: remind.revision.next(now))
        }
        guard old.live != new.live, !old.live.idle || !new.live.idle else { return }
        let revision = max(slot, lastSessionEdit ?? .initial).next(now)
        lastSessionEdit = revision
        if !new.live.idle && old.live.id != new.live.id {
            slot = revision
        }
        if !old.live.idle && old.live.id != new.live.id {
            let entry = new.saved.flatMap { $0.id == old.live.id ? $0 : nil }
            finished[old.live.id.uuidString] = Versioned(value: entry, revision: revision)
        }
        active = new.live.idle ? nil : Versioned(value: new.live, revision: revision)
    }

    func merged(with other: Archive) -> Archive {
        var combined = self
        combined.minutes = minutes.newer(other.minutes)
        combined.remind = remind.newer(other.remind)
        combined.finished.merge(other.finished) { a, b in
            // If two devices end the same task, never replace a real record with an empty one.
            if (a.value == nil) != (b.value == nil) { return a.value == nil ? b : a }
            return a.newer(b)
        }
        combined.slot = max(slot, other.slot)
        combined.lastSessionEdit = [lastSessionEdit, other.lastSessionEdit].compactMap { $0 }.max()
        combined.active = [self, other]
            .filter { $0.slot == combined.slot }
            .compactMap(\.active)
            .max { $0.revision < $1.revision }
        if let id = combined.active?.value.id, combined.finished[id.uuidString] != nil {
            combined.active = nil
        }
        return combined
    }

    func validate() throws {
        guard version == 1, (1...180).contains(minutes.value),
              finished.allSatisfy({ $0.value.value == nil || $0.value.value?.id.uuidString == $0.key })
        else { throw StoreError.unreadable }
        if let live = active?.value {
            guard !live.idle, !live.name.isEmpty, finished[live.id.uuidString] == nil,
                  (1...180).contains(live.target), live.restMinutes == 5 || live.restMinutes == 15
            else { throw StoreError.unreadable }
        }
    }
}

enum StoreError: Error { case unreadable, accountChanged, notSignedIn, noCloud }

struct DeviceFile: Codable, Equatable, Sendable {
    var archive = Archive()
    var cloudEnabled = true
    // CloudKit's opaque user record name is only used to keep accounts isolated.
    var owner: String?
}

struct DiskStore: Sendable {
    let url: URL
    func load() throws -> DeviceFile {
        if !FileManager.default.fileExists(atPath: url.path) { return DeviceFile() }
        let file = try PropertyListDecoder().decode(DeviceFile.self, from: Data(contentsOf: url))
        try file.archive.validate()
        return file
    }

    func save(_ file: DeviceFile) throws {
        try file.archive.validate()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(file).write(to: url, options: .atomic)
    }
}
