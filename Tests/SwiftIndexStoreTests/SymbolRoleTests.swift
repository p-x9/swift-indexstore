import XCTest
@testable import SwiftIndexStore

final class SymbolRoleTests: XCTestCase {
    static var indexStore: IndexStore!
    static var space: IndexSpace!

    var indexStore: IndexStore { Self.indexStore }

    override class func setUp() {
        space = try! IndexSpace.create(with: .init())
        try! space.addSource(
            name: "Roles.swift",
            module: "RoleModule",
            sourceCode: """
            struct Declared {
                func method() {}
            }
            func caller(value: Declared) {
                value.method()
                _ = "text".count
            }
            """
        )
        try! space.index()
        let lib = try! LibIndexStore.open()
        indexStore = try! IndexStore.open(store: space.indexStorePath, lib: lib)
    }

    override class func tearDown() {
        indexStore = nil
        space = nil
    }

    private func symbols() throws -> [String: IndexStoreSymbol] {
        let unit = try XCTUnwrap(indexStore.units().first { $0.name?.contains("Roles") ?? false })
        let record = try XCTUnwrap(indexStore.recordDependencies(for: unit).compactMap(\.record).first)
        var result: [String: IndexStoreSymbol] = [:]
        try indexStore.forEachSymbols(for: record) { symbol in
            if let name = symbol.name {
                result[name] = symbol
            }
            return true
        }
        return result
    }

    func testRolesSummarizeTheRecord() throws {
        let symbols = try symbols()
        let method = try XCTUnwrap(symbols["method()"])
        XCTAssertTrue(method.roles.contains(.definition))
        XCTAssertTrue(method.roles.contains(.call))
        XCTAssertTrue(try XCTUnwrap(symbols["caller(value:)"]).relatedRoles.contains(.calledBy))

        let count = try XCTUnwrap(symbols["count"])
        XCTAssertFalse(count.roles.contains(.definition))
        XCTAssertFalse(count.roles.contains(.declaration))
        XCTAssertTrue(count.roles.contains(.reference))
    }

    func testOccurrencesOfSymbolsWhere() throws {
        let unit = try XCTUnwrap(indexStore.units().first { $0.name?.contains("Roles") ?? false })
        let record = try XCTUnwrap(indexStore.recordDependencies(for: unit).compactMap(\.record).first)

        var names: [String] = []
        try indexStore.forEachOccurrences(for: record, ofSymbolsWhere: { $0.name == "method()" }) { occurrence in
            names.append(occurrence.symbol.name ?? "")
            return true
        }
        XCTAssertEqual(names, ["method()", "method()"])

        var related: [String] = []
        try indexStore.forEachOccurrences(
            for: record,
            ofSymbolsWhere: { _ in false },
            relatedToSymbolsWhere: { $0.name == "caller(value:)" }
        ) { occurrence in
            related.append(occurrence.symbol.name ?? "")
            return true
        }
        XCTAssertTrue(related.contains("method()"))
        XCTAssertFalse(related.contains("caller(value:)"))

        var none = 0
        try indexStore.forEachOccurrences(for: record, ofSymbolsWhere: { _ in false }) { _ in
            none += 1
            return true
        }
        XCTAssertEqual(none, 0)
    }
}
