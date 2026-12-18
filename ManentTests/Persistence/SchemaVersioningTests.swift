import XCTest
import SwiftData
@testable import Manent

@MainActor
final class SchemaVersioningTests: XCTestCase {
    func testCurrentSchemaIsTheLatestVersionInTheMigrationPlan() {
        let latest = ManentMigrationPlan.schemas.last.map { ObjectIdentifier($0) }
        XCTAssertEqual(latest, ObjectIdentifier(SchemaV1.self))
        XCTAssertEqual(SchemaV1.versionIdentifier, Schema.Version(1, 0, 0))
        XCTAssertEqual(ModelContainerFactory.schema.entities.count, SchemaV1.models.count)
    }

    func testVersionedContainerSavesAndReportsSuccess() throws {
        let container = try ModelContainerFactory.createInMemoryContainer()
        let context = container.mainContext
        context.insert(Meeting(title: "Invented planning sync"))
        XCTAssertTrue(context.saveLogged("test.insert"))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 1)
    }
}
