import Foundation
import SwiftData

/// The first released shape of the on-device store. Every future model change adds a `SchemaV2`
/// (with its own copies of the changed models) and a stage in `ManentMigrationPlan`, so stores
/// written by older versions open and migrate instead of failing.
public enum SchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    public static var models: [any PersistentModel.Type] {
        [
            Meeting.self,
            TranscriptSegment.self,
            Speaker.self,
            Summary.self,
            ActionItem.self,
            Note.self,
            Tag.self,
            Folder.self
        ]
    }
}

/// Ordered schema versions and the migrations between them. There is one version so far, so no stages.
public enum ManentMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}

/// Builds the app's SwiftData container: on disk in Application Support, or in memory for tests.
@MainActor
public final class ModelContainerFactory {
    
    /// Complete canonical schema defining all 8 persistence entities
    public static let schema: Schema = Schema(versionedSchema: SchemaV1.self)
    
    /// In-memory container strictly for unit tests and deterministic isolation
    public static func createInMemoryContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true
        )
        return try ModelContainer(for: schema, migrationPlan: ManentMigrationPlan.self,
                                  configurations: [configuration])
    }
    
    
    /// Standard production container writing to disk Application Support
    public static func createProductionContainer() throws -> ModelContainer {
        // Exclude both current and newly created local meeting files from device
        // backups. Explicit user exports remain separate actions.
        for location in [URL.documentsDirectory, URL.applicationSupportDirectory] {
            var directory = location
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
        }
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, migrationPlan: ManentMigrationPlan.self,
                                  configurations: [configuration])
    }
}
