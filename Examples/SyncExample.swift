/// Example: Syncing server records between devices with field-level conflict resolution.

import Foundation
import ICloudSyncAgent

// 1. Define a syncable record
struct ServerRecord: SyncableRecord {
    let syncMetadata: SyncMetadata
    let hostname: String
    let port: Int
    let label: String
    let lastConnected: Date?

    /// Field-level merge: take the most recent value for each field.
    func mergingFields(with remote: ServerRecord) -> ServerRecord {
        let localNewer = syncMetadata.modifiedAt > remote.syncMetadata.modifiedAt
        return ServerRecord(
            syncMetadata: localNewer ? syncMetadata : remote.syncMetadata,
            hostname: remote.hostname,  // Always accept remote hostname changes
            port: localNewer ? port : remote.port,
            label: localNewer ? label : remote.label,
            lastConnected: [lastConnected, remote.lastConnected]
                .compactMap { $0 }
                .max() // Keep the most recent connection time
        )
    }
}

// 2. Create the sync engine
let engine = SyncEngine<ServerRecord>(
    deviceID: "iPhone-Nick",
    conflictStrategy: .fieldLevelMerge,
    batchSize: 50,
    onStateChange: { state in
        switch state {
        case .idle: print("Sync idle")
        case .fetching: print("Fetching remote changes...")
        case .merging(let resolved, let conflicts):
            print("Merging: \(resolved) resolved, \(conflicts) conflicts")
        case .pushing: print("Pushing local changes...")
        case .completed(let result):
            print("Sync complete: \(result.fetched) fetched, \(result.pushed) pushed, "
                + "\(result.conflictsResolved) conflicts resolved in \(result.duration)s")
        case .failed(let error):
            print("Sync failed: \(error)")
        }
    }
)

// 3. Run a sync cycle
let localRecords = [
    ServerRecord(
        syncMetadata: SyncMetadata(recordID: SyncID("srv-001"), modifiedBy: "iPhone-Nick"),
        hostname: "prod.example.com",
        port: 22,
        label: "Production",
        lastConnected: Date()
    )
]

Task {
    do {
        let result = try await engine.sync(
            localRecords: localRecords,
            fetchRemote: {
                // In production, this fetches from CloudKit
                return []
            }
        )
        print("Sync completed successfully: \(result)")
    } catch {
        print("Sync error: \(error)")
    }
}
