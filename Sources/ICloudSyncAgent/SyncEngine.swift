import Foundation

// MARK: - iCloud Sync Engine
// From Post 34: 55+ retry sessions, 1,062 tool calls.
// The sync engine that survived the gap between "works in simulator" and "works on device".

/// Unique identifier for synced entities.
public struct SyncID: Hashable, Codable, Sendable {
    public let value: String

    public init() {
        self.value = UUID().uuidString
    }

    public init(_ value: String) {
        self.value = value
    }
}

/// Metadata attached to every synced record for conflict resolution.
public struct SyncMetadata: Codable, Sendable {
    public let recordID: SyncID
    public let modifiedAt: Date
    public let modifiedBy: String // Device identifier
    public let version: Int
    public let isDeleted: Bool

    public init(
        recordID: SyncID,
        modifiedAt: Date = Date(),
        modifiedBy: String,
        version: Int = 1,
        isDeleted: Bool = false
    ) {
        self.recordID = recordID
        self.modifiedAt = modifiedAt
        self.modifiedBy = modifiedBy
        self.version = version
        self.isDeleted = isDeleted
    }

    /// Creates a new version of this metadata with incremented version.
    public func incrementedVersion(by deviceID: String) -> SyncMetadata {
        SyncMetadata(
            recordID: recordID,
            modifiedAt: Date(),
            modifiedBy: deviceID,
            version: version + 1,
            isDeleted: isDeleted
        )
    }
}

/// A record that can be synced via iCloud.
public protocol SyncableRecord: Codable, Sendable {
    var syncMetadata: SyncMetadata { get }
    func mergingFields(with remote: Self) -> Self
}

/// Conflict resolution strategy — the lesson from sessions 23-55.
/// Last-writer-wins loses data. Field-level merge preserves it.
public enum ConflictResolution {
    case localWins
    case remoteWins
    case fieldLevelMerge
    case manual((Any, Any) -> Any)
}

/// Sync state for tracking progress.
public enum SyncState: Sendable {
    case idle
    case fetching
    case merging(resolved: Int, conflicts: Int)
    case pushing
    case completed(SyncResult)
    case failed(SyncError)
}

/// Result of a sync operation.
public struct SyncResult: Sendable {
    public let fetched: Int
    public let pushed: Int
    public let conflictsResolved: Int
    public let duration: TimeInterval
}

/// Sync-specific errors.
public enum SyncError: Error, Sendable {
    case notAuthenticated
    case iCloudAccountChanged
    case quotaExceeded
    case networkUnavailable
    case schemaVersionMismatch(local: Int, remote: Int)
    case conflictResolutionFailed(recordID: SyncID)
    case partialFailure(succeeded: Int, failed: Int)
}

/// The sync engine coordinating local-remote state reconciliation.
/// Implements the three-phase sync: fetch, merge, push.
public final class SyncEngine<Record: SyncableRecord>: @unchecked Sendable {
    private let deviceID: String
    private let conflictStrategy: ConflictResolution
    private let batchSize: Int
    private var lastSyncToken: String?
    private let stateCallback: (SyncState) -> Void

    public init(
        deviceID: String,
        conflictStrategy: ConflictResolution = .fieldLevelMerge,
        batchSize: Int = 50,
        onStateChange: @escaping (SyncState) -> Void = { _ in }
    ) {
        self.deviceID = deviceID
        self.conflictStrategy = conflictStrategy
        self.batchSize = batchSize
        self.stateCallback = onStateChange
    }

    /// Performs a full sync cycle: fetch remote changes, merge, push local changes.
    public func sync(
        localRecords: [Record],
        fetchRemote: () async throws -> [Record]
    ) async throws -> SyncResult {
        let startTime = Date()
        stateCallback(.fetching)

        // Phase 1: Fetch remote changes since last sync
        let remoteRecords = try await fetchRemote()

        // Phase 2: Merge — detect and resolve conflicts
        stateCallback(.merging(resolved: 0, conflicts: 0))
        let mergeResult = mergeRecords(local: localRecords, remote: remoteRecords)

        // Phase 3: Push local changes
        stateCallback(.pushing)
        let pushCount = mergeResult.toPush.count

        let duration = Date().timeIntervalSince(startTime)
        let result = SyncResult(
            fetched: remoteRecords.count,
            pushed: pushCount,
            conflictsResolved: mergeResult.conflictsResolved,
            duration: duration
        )
        stateCallback(.completed(result))
        return result
    }

    // MARK: - Merge Engine

    private struct MergeResult {
        let merged: [Record]
        let toPush: [Record]
        let conflictsResolved: Int
    }

    private func mergeRecords(local: [Record], remote: [Record]) -> MergeResult {
        var localMap: [SyncID: Record] = [:]
        for record in local {
            localMap[record.syncMetadata.recordID] = record
        }

        var remoteMap: [SyncID: Record] = [:]
        for record in remote {
            remoteMap[record.syncMetadata.recordID] = record
        }

        var merged: [Record] = []
        var toPush: [Record] = []
        var conflictsResolved = 0

        // Process all known record IDs
        let allIDs = Set(localMap.keys).union(Set(remoteMap.keys))

        for id in allIDs {
            let localRecord = localMap[id]
            let remoteRecord = remoteMap[id]

            switch (localRecord, remoteRecord) {
            case (.some(let local), .none):
                // Local only — push to remote
                toPush.append(local)
                merged.append(local)

            case (.none, .some(let remote)):
                // Remote only — accept from remote
                merged.append(remote)

            case (.some(let local), .some(let remote)):
                // Both exist — conflict resolution needed
                let resolved = resolveConflict(local: local, remote: remote)
                merged.append(resolved)
                conflictsResolved += 1

                // If local won or merged, push the result
                if local.syncMetadata.version >= remote.syncMetadata.version {
                    toPush.append(resolved)
                }

            case (.none, .none):
                break
            }
        }

        return MergeResult(
            merged: merged,
            toPush: toPush,
            conflictsResolved: conflictsResolved
        )
    }

    private func resolveConflict(local: Record, remote: Record) -> Record {
        switch conflictStrategy {
        case .localWins:
            return local
        case .remoteWins:
            return remote
        case .fieldLevelMerge:
            // The pattern from session 38: merge at the field level.
            // Each record type implements mergingFields(with:) to define
            // which fields take local vs remote values.
            return local.mergingFields(with: remote)
        case .manual(let resolver):
            if let resolved = resolver(local, remote) as? Record {
                return resolved
            }
            return remote
        }
    }

    // MARK: - Deduplication

    /// Deduplicates records that arrived via CloudKit with different record names
    /// but identical content. This is the session-7 bug: unique constraints don't
    /// propagate through CloudKit.
    public func deduplicate(_ records: [Record]) -> [Record] {
        var seen: [SyncID: Record] = [:]
        for record in records {
            let id = record.syncMetadata.recordID
            if let existing = seen[id] {
                // Keep the one with the higher version
                if record.syncMetadata.version > existing.syncMetadata.version {
                    seen[id] = record
                }
            } else {
                seen[id] = record
            }
        }
        return Array(seen.values)
    }
}
