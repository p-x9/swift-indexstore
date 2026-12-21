import XCTest
@testable import SwiftIndexStore

final class SystemRecordTests: XCTestCase {
    static var indexStore: IndexStore!
    static var space: IndexSpace!

    var indexStore: IndexStore { Self.indexStore }

    override class func setUp() {
        space = try! IndexSpace.create(with: .init())
        space.extraArguments = ["-index-system-modules"]
        try! space.addSource(
            name: "UsesStdlib.swift",
            module: "SystemRecordModule",
            sourceCode: """
            func uses() -> [String] {
                ["a", "b"].map { $0.uppercased() }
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

    /// Reading every symbol of the system records must not trap, even when the
    /// toolchain emits symbol kinds or sub-kinds unknown to this library.
    func testReadAllSystemSymbols() throws {
        var systemRecordCount = 0
        var symbolCount = 0
        var subKinds = Set<IndexStoreSymbol.SubKind>()
        for unit in indexStore.units(includeSystem: true) {
            for dependency in try indexStore.recordDependencies(for: unit) {
                guard let record = dependency.record, record.isSystem else { continue }
                systemRecordCount += 1
                try indexStore.forEachSymbols(for: record) { symbol in
                    symbolCount += 1
                    subKinds.insert(symbol.subKind)
                    return true
                }
            }
        }
        XCTAssertGreaterThan(systemRecordCount, 0)
        XCTAssertGreaterThan(symbolCount, 0)
        #if compiler(>=6.4)
        // The Swift 6.4 standard library declares `borrow` / `mutate` accessors.
        XCTAssertTrue(subKinds.contains(.swiftAccessorBorrow))
        XCTAssertTrue(subKinds.contains(.swiftAccessorMutate))
        #endif
    }
}
