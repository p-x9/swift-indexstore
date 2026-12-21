import XCTest
@testable import SwiftIndexStore

final class SymbolPropertyTests: XCTestCase {
    static var indexStore: IndexStore!
    static var space: IndexSpace!

    var indexStore: IndexStore { Self.indexStore }

    override class func setUp() {
        space = try! IndexSpace.create(with: .init())
        try! space.addSource(
            name: "AccessLevels.swift",
            module: "PropertyModule",
            sourceCode: """
            public func publicFunction() {}
            package func packageFunction() {}
            func internalFunction() {}
            fileprivate func fileprivateFunction() {}
            private func privateFunction() {}
            func asyncFunction() async {}
            func withLocal() {
                let localValue = 1
                _ = localValue
            }
            """
        )
        space.extraArguments = ["-package-name", "PropertyPackage", "-index-include-locals"]
        try! space.index()
        let lib = try! LibIndexStore.open()
        indexStore = try! IndexStore.open(store: space.indexStorePath, lib: lib)
    }

    override class func tearDown() {
        indexStore = nil
        space = nil
    }

    private func symbols() throws -> [String: IndexStoreSymbol.Property] {
        let unit = try XCTUnwrap(indexStore.units().first { $0.name?.contains("AccessLevels") ?? false })
        let record = try XCTUnwrap(indexStore.recordDependencies(for: unit).compactMap(\.record).first)
        var result: [String: IndexStoreSymbol.Property] = [:]
        try indexStore.forEachSymbols(for: record) { symbol in
            if let name = symbol.name {
                result[name] = symbol.properties
            }
            return true
        }
        return result
    }

    func testProperties() throws {
        let properties = try symbols()
        XCTAssertTrue(try XCTUnwrap(properties["asyncFunction()"]).contains(.swiftAsync))
        XCTAssertTrue(try XCTUnwrap(properties["localValue"]).contains(.local))
        XCTAssertFalse(try XCTUnwrap(properties["publicFunction()"]).contains(.swiftAsync))
    }

    func testSwiftAccessControl() throws {
        let properties = try symbols()
        // Not every toolchain records access control (e.g. the Swift 6.4 toolchain in Xcode does not).
        guard properties.values.contains(where: { $0.swiftAccessControl != nil }) else {
            throw XCTSkip("The toolchain does not record access control")
        }
        XCTAssertEqual(properties["publicFunction()"]?.swiftAccessControl, .public)
        XCTAssertEqual(properties["packageFunction()"]?.swiftAccessControl, .package)
        XCTAssertEqual(properties["internalFunction()"]?.swiftAccessControl, .internal)
        XCTAssertEqual(properties["fileprivateFunction()"]?.swiftAccessControl, .filePrivate)
        XCTAssertEqual(properties["privateFunction()"]?.swiftAccessControl, .lessThanFilePrivate)
    }
}
