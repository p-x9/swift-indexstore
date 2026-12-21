import _CIndexStore

public struct IndexStoreSymbol {
    public enum Kind: UInt32 {
        case unknown = 0
        case module = 1
        case namespace = 2
        case namespaceAlias = 3
        case macro = 4
        case `enum` = 5
        case `struct` = 6
        case `class` = 7
        case `protocol` = 8
        case `extension` = 9
        case union = 10
        case `typealias` = 11
        case function = 12
        case variable = 13
        case field = 14
        case enumConstant = 15
        case instanceMethod = 16
        case classMethod = 17
        case staticMethod = 18
        case instanceProperty = 19
        case classProperty = 20
        case staticProperty = 21
        case constructor = 22
        case destructor = 23
        case conversionFunction = 24
        case parameter = 25
        case using = 26
        case concept = 27
        case commentTag = 1000
    }

    public enum SubKind: UInt32 {
        case none = 0
        case cxxCopyConstructor = 1
        case cxxMoveConstructor = 2
        case accessorGetter = 3
        case accessorSetter = 4
        case usingTypeName = 5
        case usingValue = 6
        case usingEnum = 7

        case swiftAccessorWillSet = 1000
        case swiftAccessorDidSet = 1001
        case swiftAccessorAddressor = 1002
        case swiftAccessorMutableAddressor = 1003
        case swiftExtensionOfStruct = 1004
        case swiftExtensionOfClass = 1005
        case swiftExtensionOfEnum = 1006
        case swiftExtensionOfProtocol = 1007
        case swiftPrefixOperator = 1008
        case swiftPostfixOperator = 1009
        case swiftInfixOperator = 1010
        case swiftSubscript = 1011
        case swiftAssociatedtype = 1012
        case swiftGenericTypeParam = 1013
        case swiftAccessorRead = 1014
        case swiftAccessorModify = 1015
        case swiftAccessorInit = 1016
        case swiftAccessorBorrow = 1017
        case swiftAccessorMutate = 1018
    }

    public struct Property: OptionSet, Hashable, OptionSetDisplayable, CustomStringConvertible {
        public let rawValue: UInt32

        public static let generic = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_GENERIC)
        public static let templatePartialSpecialization = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_TEMPLATE_PARTIAL_SPECIALIZATION)
        public static let templateSpecialization = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_TEMPLATE_SPECIALIZATION)
        public static let unittest = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_UNITTEST)
        public static let ibAnnotated = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_IBANNOTATED)
        public static let ibOutletCollection = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_IBOUTLETCOLLECTION)
        public static let gkinspectable = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_GKINSPECTABLE)
        public static let local = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_LOCAL)
        public static let protocolInterface = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_PROTOCOL_INTERFACE)
        public static let swiftAsync = Property(rawValue: INDEXSTORE_SYMBOL_PROPERTY_SWIFT_ASYNC)

        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        init(rawValue: indexstore_symbol_property_t) {
            self.rawValue = rawValue.rawValue
        }

        static let debugDescriptors: [(option: IndexStoreSymbol.Property, name: String)] = [
            (.generic, "generic"),
            (.templatePartialSpecialization, "templatePartialSpecialization"),
            (.templateSpecialization, "templateSpecialization"),
            (.unittest, "unittest"),
            (.ibAnnotated, "ibAnnotated"),
            (.ibOutletCollection, "ibOutletCollection"),
            (.gkinspectable, "gkinspectable"),
            (.local, "local"),
            (.protocolInterface, "protocolInterface"),
            (.swiftAsync, "swiftAsync")
        ]

        public var description: String {
            "Property(\(dumpOptions()))"
        }

        /// The access level of a Swift declaration, encoded in bits 17-19.
        /// `nil` when the toolchain does not record it (or for non-Swift symbols).
        public var swiftAccessControl: SwiftAccessControl? {
            SwiftAccessControl(rawValue: rawValue & SwiftAccessControl.mask)
        }
    }

    /// The access level of a Swift declaration, as recorded in ``Property``.
    public enum SwiftAccessControl: UInt32, CaseIterable {
        /// `private`, or anything more restrictive than `fileprivate`.
        case lessThanFilePrivate = 0x2_0000 // 1 << 17
        case filePrivate = 0x4_0000 // 1 << 18
        case `internal` = 0x6_0000 // 1 << 18 | 1 << 17
        case package = 0x8_0000 // 1 << 19
        /// `public` declarations exposed as SPI.
        case spi = 0xA_0000 // 1 << 19 | 1 << 17
        case `public` = 0xC_0000 // 1 << 19 | 1 << 18

        static let mask: UInt32 = 0xE_0000
    }

    public enum Language: UInt32 {
        case c = 0
        case objc = 1
        case cxx = 2
        case swift = 100
    }

    public var usr: String?
    public var name: String?
    public var kind: Kind
    public var subKind: SubKind
    public var language: Language
    public var properties: Property
    /// The roles of all occurrences of the symbol in the record, e.g. whether the record declares it.
    public var roles: IndexStoreOccurrence.Role
    /// The roles of all relations to the symbol from occurrences in the record.
    public var relatedRoles: IndexStoreOccurrence.Role

    /// Only valid while the record reader that produced this symbol is alive.
    let anchor: indexstore_symbol_t?
    let scope: RecordScope?
}
