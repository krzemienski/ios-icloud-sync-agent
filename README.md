# iCloud Sync Agent

iCloud sync engine with field-level conflict resolution, built from the hard lessons of 55+ retry sessions and 1,062 tool calls.

## Quick Start

```swift
// Add to Package.swift dependencies:
.package(url: "https://github.com/krzemienski/ios-icloud-sync-agent", from: "0.1.0")
```

## Architecture

Three-phase sync cycle: **Fetch** remote changes, **Merge** with conflict resolution, **Push** local changes.

The key insight from Post 34: last-writer-wins loses user data. Field-level merge preserves it by letting each record type define which fields take local vs remote values.

## Usage

```swift
let engine = SyncEngine<ServerRecord>(
    deviceID: "iPhone-Nick",
    conflictStrategy: .fieldLevelMerge,
    onStateChange: { state in print(state) }
)

let result = try await engine.sync(
    localRecords: localRecords,
    fetchRemote: { try await cloudKit.fetchChanges() }
)
```

## Key Patterns

- **SyncMetadata** on every record: version counter, device ID, modification timestamp
- **Field-level merge** via `mergingFields(with:)` protocol method
- **Deduplication** for CloudKit records that arrive with different record names but same content
- **Batch processing** with configurable batch size for large datasets

## Files

| File | Description |
|------|-------------|
| `SyncEngine.swift` | Three-phase sync, conflict resolution, deduplication |

Part of the [Agentic Development](https://github.com/krzemienski/agentic-development-guide) blog series — Post 34.
