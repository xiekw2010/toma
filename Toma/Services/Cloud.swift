import CloudKit
import Foundation
#if os(macOS)
import Security
#endif

protocol CloudService: Sendable {
    func account() async throws -> String
    func reconcile(_ archive: Archive, owner: String) async throws -> Archive
}

/// One shared record in the user's *private* database permits an atomic
/// compare-and-swap of the live timer, preferences and completed Sessions.
/// Fetch just the change tag when idle. Work offline if a fetch fails.
actor PrivateCloud: CloudService {
    static let identifier = "iCloud.com.xiekw2010.toma"
    private let id: CKRecord.ID

    init(recordName: String = "personal-v1") {
        id = CKRecord.ID(recordName: recordName)
    }
    private var cached: (owner: String, tag: String, archive: Archive)?
    private lazy var container = CKContainer(identifier: Self.identifier)

    func account() async throws -> String {
        #if os(macOS)
        // Running an ad-hoc build without CloudKit entitlements must stay local.
        guard let task = SecTaskCreateFromSelf(nil),
              let ids = SecTaskCopyValueForEntitlement(
                task, "com.apple.developer.icloud-container-identifiers" as CFString, nil
              ) as? [String], ids.contains(Self.identifier) else { throw StoreError.noCloud }
        #endif
        guard try await container.accountStatus() == .available else {
            cached = nil
            throw StoreError.notSignedIn
        }
        return try await container.userRecordID().recordName
    }

    func reconcile(_ archive: Archive, owner: String) async throws -> Archive {
        for attempt in 0..<3 {
            do {
                return try await exchange(archive, owner: owner)
            } catch let e as CKError where e.code == .serverRecordChanged && attempt < 2 {
                cached = nil
            }
        }
        throw StoreError.unreadable
    }

    private func exchange(_ local: Archive, owner: String) async throws -> Archive {
        try Task.checkCancellation()
        let db = container.privateCloudDatabase
        var record: CKRecord
        var remote = Archive()
        do {
            if let cache = cached, cache.owner == owner, local == cache.archive {
                let headers = try await db.records(for: [id], desiredKeys: [])
                if let header = try headers[id]?.get(), header.recordChangeTag == cache.tag { return local }
            }
            record = try await db.record(for: id)
            let bytes: Data
            if let payload = record["payload"] as? Data {
                bytes = payload
            } else if let url = (record["largePayload"] as? CKAsset)?.fileURL {
                bytes = try Data(contentsOf: url)
            } else { throw StoreError.unreadable }
            remote = try Self.unpack(bytes)
        } catch let e as CKError where e.code == .unknownItem {
            record = CKRecord(recordType: "TomaArchive", recordID: id)
            cached = nil
        }
        let merged = local.merged(with: remote)
        if merged != remote {
            let data = try Self.pack(merged)
            var temporary: URL?
            defer {
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
            }
            if data.count < 700_000 {
                record["payload"] = data as NSData
                if record["largePayload"] != nil { record["largePayload"] = nil }
            } else {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try data.write(to: url, options: .atomic)
                temporary = url
                if record["payload"] != nil { record["payload"] = nil }
                record["largePayload"] = CKAsset(fileURL: url)
            }
            try Task.checkCancellation()
            guard try await account() == owner else { throw StoreError.accountChanged }
            try Task.checkCancellation()
            let changed = try await db.modifyRecords(
                saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false
            )
            guard let saved = try changed.saveResults[id]?.get() else { throw StoreError.unreadable }
            record = saved
        }
        if let tag = record.recordChangeTag { cached = (owner, tag, merged) }
        return merged
    }

    static func pack(_ archive: Archive) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(archive) as NSData
        return try data.compressed(using: .zlib) as Data
    }

    static func unpack(_ data: Data) throws -> Archive {
        do {
            let raw = try (data as NSData).decompressed(using: .zlib) as Data
            let archive = try PropertyListDecoder().decode(Archive.self, from: raw)
            try archive.validate()
            return archive
        } catch { throw StoreError.unreadable }
    }
}

extension SyncState {
    static func failure(_ error: Error) -> SyncState {
        switch error {
        case StoreError.accountChanged: .otherAccount
        case StoreError.notSignedIn: .unavailable
        case StoreError.unreadable: .damaged
        case StoreError.noCloud: .setup
        case let e as CKError where e.code == .notAuthenticated: .unavailable
        case let e as CKError where e.code == .quotaExceeded: .quota
        case let e as CKError where e.code == .serverRejectedRequest: .serverError
        case let e as CKError where [.badContainer, .missingEntitlement, .permissionFailure, .badDatabase].contains(e.code): .setup
        default: .pending
        }
    }
}
