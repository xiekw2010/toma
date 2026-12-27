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

/// Version 1 stored these as Versioned<Entry?>. A nil value alone means
/// "ended empty", which must still yield to a real finish on another device.
private struct FinishedSession: Codable, Equatable, Sendable {
    let value: Entry?
    let revision: Revision
    var deleted: Bool?

    func merged(with other: Self) -> Self {
        // An explicit deletion wins even against a later offline finish.
        if (deleted == true) != (other.deleted == true) { return deleted == true ? self : other }
        if (value == nil) != (other.value == nil) { return value == nil ? other : self }
        return revision < other.revision ? other : self
    }
}

/// Clearing a field advances its revision too, so an older offline edit
/// cannot bring it back. A change to the other field is independent.
private struct FeedbackRecord: Codable, Equatable, Sendable {
    var mood = Versioned<FocusMood?>(value: nil, revision: .initial)
    var note = Versioned(value: "", revision: .initial)
    var goal: Versioned<String>?

    var value: SessionFeedback { SessionFeedback(mood: mood.value, note: note.value, goal: goal?.value ?? "") }

    func merged(with other: Self) -> Self {
        Self(mood: mood.newer(other.mood), note: note.newer(other.note), goal: latest(goal, other.goal))
    }
}

private func latest<T>(_ lhs: Versioned<T>?, _ rhs: Versioned<T>?) -> Versioned<T>? {
    guard let lhs, let rhs else { return lhs ?? rhs }
    return lhs.newer(rhs)
}

private struct LibraryRecord: Codable, Equatable, Sendable {
    var name: Versioned<String>?
    var placement: Versioned<SessionPlacement>?
    var focusMinutes: Versioned<Int>?

    func merged(with other: Self) -> Self {
        Self(name: latest(name, other.name), placement: latest(placement, other.placement),
             focusMinutes: latest(focusMinutes, other.focusMinutes))
    }

    var value: SessionOrganization {
        SessionOrganization(name: name?.value, placement: placement?.value ?? .recent,
                            focusMinutes: focusMinutes?.value)
    }
}

/// Only user data crosses devices.
struct Archive: Codable, Equatable, Sendable {
    private(set) var version = 1
    // The latest start owns the slot, even after it ends. Pauses and other
    // edits order changes within that Session only. They never claim the slot.
    private(set) var slot = Revision.initial
    // Keep the high-water mark even when an edit is for a superseded Session.
    // An absent value is valid for snapshots written before this field existed.
    private var lastSessionEdit: Revision?
    private(set) var active: Versioned<Session>?
    private var finished: [String: FinishedSession] = [:]
    // Absent in v1 and v2. Use the same UUID keys as finished.
    private var feedbackRecords: [String: FeedbackRecord]?
    private(set) var minutes = Versioned(value: 25, revision: .initial)
    private(set) var remind = Versioned(value: true, revision: .initial)
    private var libraryRecords: [UUID: LibraryRecord]?
    // Store only identities of deleted groups. A new, previously unseen visit
    // from an offline device becomes its own Session rather than reviving one.
    private var retired: Set<UUID>?

    var organization: [UUID: SessionOrganization] {
        (libraryRecords ?? [:]).mapValues(\.value)
    }

    var currentSession: Session? {
        guard var value = active?.value else { return nil }
        if retired?.contains(value.sessionID) == true { value.parentID = nil }
        value.name = libraryRecords?[value.sessionID]?.name?.value ?? value.name
        return value
    }

    private func resolved(_ entry: Entry) -> Entry {
        var value = entry
        if retired?.contains(entry.sessionID) == true { value.parentID = nil }
        value.name = libraryRecords?[value.sessionID]?.name?.value ?? entry.name
        return value
    }

    var history: [Entry] {
        finished.values.compactMap(\.value).map(resolved).sorted {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date
        }
    }

    var feedback: [UUID: SessionFeedback] {
        var result: [UUID: SessionFeedback] = [:]
        for (key, record) in feedbackRecords ?? [:] {
            if let id = finished[key]?.value?.id, record.value != SessionFeedback() {
                result[id] = record.value
            }
        }
        return result
    }

    mutating func update(from old: Model, to new: Model, now: Date = .now) {
        if new.minutes != old.minutes {
            minutes = Versioned(value: new.minutes, revision: minutes.revision.next(now))
        }
        if new.remind != old.remind {
            remind = Versioned(value: new.remind, revision: remind.revision.next(now))
        }
        if old.organization != new.organization {
            version = max(version, 4)
            if libraryRecords == nil { libraryRecords = [:] }
            for (id, item) in new.organization where item != old.organization[id] {
                var record = libraryRecords?[id] ?? LibraryRecord()
                if let name = item.name, name != record.name?.value {
                    record.name = Versioned(value: name, revision: (record.name?.revision ?? .initial).next(now))
                }
                if item.placement != record.value.placement {
                    record.placement = Versioned(value: item.placement, revision: (record.placement?.revision ?? .initial).next(now))
                }
                if let minutes = item.focusMinutes, minutes != record.focusMinutes?.value {
                    // Only explicit edits require v5. Older clients must not
                    // silently drop the setting when rewriting this archive.
                    version = max(version, 5)
                    let revision = (record.focusMinutes?.revision ?? .initial).next(now)
                    record.focusMinutes = Versioned(value: minutes, revision: revision)
                }
                libraryRecords?[id] = record
            }
        }
        if new.live.parentID != nil { version = max(version, 4) }
        guard old.live != new.live, !old.live.idle || !new.live.idle else { return }
        let revision = max(slot, lastSessionEdit ?? .initial).next(now)
        lastSessionEdit = revision
        if !new.live.idle && old.live.id != new.live.id {
            slot = revision
        }
        if !old.live.idle && old.live.id != new.live.id {
            let entry = new.saved.flatMap { $0.id == old.live.id ? $0 : nil }
            finished[old.live.id.uuidString] = FinishedSession(value: entry, revision: revision)
        }
        active = new.live.idle ? nil : Versioned(value: new.live, revision: revision)
    }

    /// Two offline devices can finish the same session. The automatic default
    /// outranks an empty field but never an explicit choice or a cleared mood.
    mutating func seedFeedback(for id: UUID) -> SessionFeedback? {
        let key = id.uuidString
        guard finished[key]?.value != nil, feedbackRecords?[key] == nil else { return nil }
        let seed = Revision(date: Revision.initial.date, tie: "default")
        let record = FeedbackRecord(mood: Versioned(value: .neutral, revision: seed))
        store(record, for: key)
        return record.value
    }

    private mutating func store(_ record: FeedbackRecord, for key: String) {
        version = max(version, record.goal == nil ? 3 : 4)
        if feedbackRecords == nil { feedbackRecords = [:] }
        feedbackRecords?[key] = record
    }

    mutating func setFeedback(_ value: SessionFeedback, for id: UUID, now: Date = .now) -> Bool {
        let key = id.uuidString
        guard finished[key]?.value != nil else { return false }
        var record = feedbackRecords?[key] ?? FeedbackRecord()
        guard record.value != value else { return false }
        if record.mood.value != value.mood {
            record.mood = Versioned(value: value.mood, revision: record.mood.revision.next(now))
        }
        if record.note.value != value.note {
            record.note = Versioned(value: value.note, revision: record.note.revision.next(now))
        }
        if record.value.goal != value.goal {
            record.goal = Versioned(value: value.goal, revision: (record.goal?.revision ?? .initial).next(now))
        }
        store(record, for: key)
        return true
    }

    mutating func deleteEntry(_ entry: Entry, now: Date = .now) -> Bool {
        let key = entry.id.uuidString
        guard let record = finished[key], record.value.map(resolved) == entry else { return false }
        // Old clients must not rewrite the archive without the deletion flag.
        version = max(version, 2)
        finished[key] = FinishedSession(value: nil, revision: record.revision.next(now), deleted: true)
        feedbackRecords?[key] = nil
        if feedbackRecords?.isEmpty == true { feedbackRecords = nil }
        return true
    }

    mutating func retireSession(_ id: UUID) {
        version = max(version, 4)
        if retired == nil { retired = [] }
        retired?.insert(id)
        libraryRecords?[id] = nil
        if libraryRecords?.isEmpty == true { libraryRecords = nil }
    }

    func merged(with other: Archive) -> Archive {
        var combined = self
        combined.version = max(version, other.version)
        let deleted = (retired ?? []).union(other.retired ?? [])
        combined.retired = deleted.isEmpty ? nil : deleted
        var library = libraryRecords ?? [:]
        library.merge(other.libraryRecords ?? [:]) { $0.merged(with: $1) }
        library = library.filter { !deleted.contains($0.key) }
        combined.libraryRecords = library.isEmpty ? nil : library
        combined.minutes = minutes.newer(other.minutes)
        combined.remind = remind.newer(other.remind)
        combined.finished.merge(other.finished) { $0.merged(with: $1) }
        var records = feedbackRecords ?? [:]
        records.merge(other.feedbackRecords ?? [:]) { $0.merged(with: $1) }
        records = records.filter { combined.finished[$0.key]?.value != nil }
        combined.feedbackRecords = records.isEmpty ? nil : records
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
        guard (1...5).contains(version), (1...180).contains(minutes.value) else { throw StoreError.unreadable }
        guard version >= 4 || (retired == nil && libraryRecords == nil && active?.value.parentID == nil),
              libraryRecords?.keys.contains(where: { retired?.contains($0) == true }) != true
        else { throw StoreError.unreadable }
        if let libraryRecords {
            for record in libraryRecords.values {
                if let duration = record.focusMinutes, version < 5 || !(1...180).contains(duration.value) {
                    throw StoreError.unreadable
                }
            }
        }
        for (key, record) in finished {
            guard UUID(uuidString: key)?.uuidString == key,
                  record.value == nil || record.value?.id.uuidString == key,
                  record.deleted == nil || (version >= 2 && record.deleted == true && record.value == nil)
            else { throw StoreError.unreadable }
        }
        if let feedbackRecords {
            guard version >= 3, feedbackRecords.keys.allSatisfy({ finished[$0]?.value != nil })
            else { throw StoreError.unreadable }
        }
        if let live = active?.value {
            guard !live.idle, !live.name.isEmpty, finished[live.id.uuidString] == nil,
                  (1...180).contains(live.target), live.restMinutes == 5 || live.restMinutes == 15
            else { throw StoreError.unreadable }
        }
    }
}

enum StoreError: Error { case unreadable, accountChanged, notSignedIn, noCloud, entryChanged }

struct DeviceFile: Codable, Equatable, Sendable {
    var archive = Archive()
    var cloudEnabled = true
    // CloudKit's opaque user record name is only used to keep accounts isolated.
    var owner: String?
    var soundEnabled: Bool?
    var showFeedback: Bool?
    var appearance: String?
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
