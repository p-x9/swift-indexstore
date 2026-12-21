import _CIndexStore
import Foundation

public final class IndexStore {

    let store: indexstore_t
    let lib: LibIndexStore

    private var unitReacherCache = [IndexStoreUnit: indexstore_unit_reader_t]()
    private let unitReacherCacheLock = UnfairLock()

    deinit {
        unitReacherCache.values.forEach { lib.unit_reader_dispose($0) }
        lib.store_dispose(store)
    }

    private init(store: indexstore_t, lib: LibIndexStore) {
        self.store = store
        self.lib = lib
    }

    public static func open(store path: URL, lib: LibIndexStore) throws -> IndexStore {
        guard let store = try lib.throwsfy({ lib.store_create(path.path, &$0) }) else {
            throw IndexStoreError.unableOpen(path)
        }
        return IndexStore(store: store, lib: lib)
    }

    fileprivate class Context<T> {
        let api: IndexStoreFunctions
        var content: T
        var error: Error?
        init(_ content: T, api: IndexStoreFunctions) {
            self.content = content
            self.api = api
        }
    }

    public func units(includeSystem: Bool = true) -> [IndexStoreUnit] {
        collect(forEachFn: { forEachUnits(includeSystem: includeSystem, $0) })
    }

    public func recordDependencies(for unit: IndexStoreUnit) throws -> [IndexStoreUnit.Dependency] {
        try collect(forEachFn: { try forEachRecordDependencies(for: unit, $0) })
    }

    public func symbols(for record: IndexStoreUnit.Dependency.Record) throws -> [IndexStoreSymbol] {
        try collect(forEachFn: { try forEachSymbols(for: record, $0) })
    }

    public func occurrences(for record: IndexStoreUnit.Dependency.Record) throws -> [IndexStoreOccurrence] {
        try collect(forEachFn: { try forEachOccurrences(for: record, $0) })
    }

    public func occurrences(for record: IndexStoreUnit.Dependency.Record,
                            symbols: [IndexStoreSymbol],
                            relatedSymbols: [IndexStoreSymbol]) throws -> [IndexStoreOccurrence] {
        try collect(forEachFn: { try forEachOccurrences(for: record, symbols: symbols, relatedSymbols: relatedSymbols, $0) })
    }

    public func relations(for occ: IndexStoreOccurrence) -> [IndexStoreRelation] {
        collect(forEachFn: { forEachRelations(for: occ, $0) })
    }

    public func mainFilePath(for unit: IndexStoreUnit) throws -> String? {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_get_main_file(reader).toSwiftString()
    }

    public func moduleName(for unit: IndexStoreUnit) throws -> String? {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_get_module_name(reader).toSwiftString()
    }

    public func target(for unit: IndexStoreUnit) throws -> String? {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_get_target(reader).toSwiftString()
    }

    /// Whether the unit was produced for a system module or a system header.
    public func isSystemUnit(_ unit: IndexStoreUnit) throws -> Bool {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_is_system_unit(reader)
    }

    /// Whether the unit describes a module (e.g. a `.pcm` or `.swiftinterface`) rather than a source file.
    public func isModuleUnit(_ unit: IndexStoreUnit) throws -> Bool {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_is_module_unit(reader)
    }

    /// Whether the unit was produced by a debug (`-Onone`) compilation.
    public func isDebugCompilation(_ unit: IndexStoreUnit) throws -> Bool {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_is_debug_compilation(reader)
    }

    /// Whether the unit has a main file. Module units usually do not.
    public func hasMainFile(_ unit: IndexStoreUnit) throws -> Bool {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_has_main_file(reader)
    }

    /// The working directory of the compilation that produced the unit.
    public func workingDirectory(for unit: IndexStoreUnit) throws -> String? {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_get_working_dir(reader).toSwiftString()
    }

    /// The output file (e.g. the object file) of the compilation that produced the unit.
    public func outputFile(for unit: IndexStoreUnit) throws -> String? {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_get_output_file(reader).toSwiftString()
    }

    /// The SDK path used by the compilation that produced the unit.
    public func sysrootPath(for unit: IndexStoreUnit) throws -> String? {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_get_sysroot_path(reader).toSwiftString()
    }

    /// The identifier of the compiler that produced the unit (e.g. `swift`, `clang`).
    public func providerIdentifier(for unit: IndexStoreUnit) throws -> String? {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_get_provider_identifier(reader).toSwiftString()
    }

    /// The version of the compiler that produced the unit.
    public func providerVersion(for unit: IndexStoreUnit) throws -> String? {
        let reader = try createUnitReader(for: unit)
        return lib.unit_reader_get_provider_version(reader).toSwiftString()
    }

    /// The time the unit was last written.
    public func modificationDate(for unit: IndexStoreUnit) throws -> Date {
        let reader = try createUnitReader(for: unit)
        var seconds: Int64 = 0
        var nanoseconds: Int64 = 0
        lib.unit_reader_get_modification_time(reader, &seconds, &nanoseconds)
        return Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanoseconds) / 1_000_000_000)
    }

    // - MARK: ForEach Functions

    public func forEachUnits(includeSystem: Bool = true, _ next: (IndexStoreUnit) throws -> Bool) rethrows {
        if includeSystem {
            try _forEachUnits(next)
        } else {
            try _forEachUnits { unit in
                let reader = try createUnitReader(for: unit)
                let isSystem = lib.unit_reader_is_system_unit(reader)

                if !isSystem {
                    return try next(unit)
                }

                return true
            }
        }
    }

    public func forEachRecordDependencies(for unit: IndexStoreUnit, _ next: (IndexStoreUnit.Dependency) throws -> Bool) throws {
        let reader = try createUnitReader(for: unit)
        typealias Ctx = Context<((IndexStoreUnit.Dependency) throws -> Bool)>
        try withoutActuallyEscaping(next) { next in
            let handler = Ctx(next, api: lib.functions)
            let ctx = Unmanaged.passUnretained(handler).toOpaque()
            _ = lib.unit_reader_dependencies_apply_f(reader, ctx) { ctx, dependency -> Bool in
                let ctx = Unmanaged<Ctx>.fromOpaque(ctx!).takeUnretainedValue()
                let dependency = IndexStore.createUnitDependency(from: dependency, api: ctx.api)
                do { return try ctx.content(dependency) } catch {
                    ctx.error = error
                    return false
                }
            }
            if let error = handler.error {
                throw error
            }
        }
    }

    /// Calls `next` for every symbol of the record.
    ///
    /// The symbols can be passed to ``forEachOccurrences(for:symbols:relatedSymbols:language:_:)``
    /// for the same record only while this call has not returned yet.
    public func forEachSymbols(for record: IndexStoreUnit.Dependency.Record, _ next: (IndexStoreSymbol) throws -> Bool) throws {
        guard let reader = try lib.throwsfy({ lib.record_reader_create(store, record.name, &$0) }) else {
            throw IndexStoreError.unableCreateRecordReader(record.name)
        }
        let scope = RecordScope(recordName: record.name)
        defer {
            scope.isAlive = false
            lib.record_reader_dispose(reader)
        }
        typealias Ctx = Context<(next: (IndexStoreSymbol) throws -> Bool, scope: RecordScope)>
        try withoutActuallyEscaping(next) { next in
            let handler = Ctx((next, scope), api: lib.functions)
            let ctx = Unmanaged.passUnretained(handler).toOpaque()
            // Cached, so that each symbol stays valid until the reader is disposed: `nocache` reads every symbol
            // into one temporary, which the next symbol overwrites.
            _ = lib.record_reader_symbols_apply_f(reader, false, ctx) { ctx, symbol -> Bool in
                let ctx = Unmanaged<Ctx>.fromOpaque(ctx!).takeUnretainedValue()
                let sym = IndexStore.createSymbol(from: symbol, scope: ctx.content.scope, api: ctx.api)
                do { return try ctx.content.next(sym) } catch {
                    ctx.error = error
                    return false
                }
            }
            if let error = handler.error {
                throw error
            }
        }
    }

    public func forEachOccurrences(for record: IndexStoreUnit.Dependency.Record,
                                   symbols: [IndexStoreSymbol],
                                   relatedSymbols: [IndexStoreSymbol],
                                   language: IndexStoreSymbol.Language? = nil,
                                   _ next: (IndexStoreOccurrence) throws -> Bool) throws {
        // Symbols are matched by their index inside the record they were read from, through a pointer
        // owned by that record's reader. Symbols from another record would silently match unrelated
        // declarations, and symbols whose reader is gone would read freed memory.
        for symbol in symbols + relatedSymbols {
            precondition(
                symbol.scope?.isAlive == true,
                "The symbol is no longer valid. Filter with symbols obtained inside forEachSymbols / forEachOccurrences for the same record."
            )
            precondition(
                symbol.scope?.recordName == record.name,
                "The symbol was read from record '\(symbol.scope?.recordName ?? "")', not '\(record.name ?? "")'."
            )
        }

        guard let reader = try lib.throwsfy({ lib.record_reader_create(store, record.name, &$0) }) else {
            throw IndexStoreError.unableCreateRecordReader(record.name)
        }
        let scope = RecordScope(recordName: record.name)
        defer {
            scope.isAlive = false
            lib.record_reader_dispose(reader)
        }
        var symbols = symbols.map { $0.anchor }
        var relatedSymbols = relatedSymbols.map { $0.anchor }
        try forEachOccurrences(
            reader: reader, record: record, scope: scope,
            symbols: &symbols, relatedSymbols: &relatedSymbols,
            language: language, next
        )
    }

    /// Calls `next` for the occurrences of `symbols` and those related to `relatedSymbols`, read by `reader`.
    private func forEachOccurrences(
        reader: indexstore_record_reader_t,
        record: IndexStoreUnit.Dependency.Record,
        scope: RecordScope,
        symbols: inout [indexstore_symbol_t?],
        relatedSymbols: inout [indexstore_symbol_t?],
        language: IndexStoreSymbol.Language?,
        _ next: (IndexStoreOccurrence) throws -> Bool
    ) throws {
        typealias Ctx = Context<(
            next: (IndexStoreOccurrence) throws -> Bool,
            recordPath: String?,
            isSystem: Bool,
            language: UInt32?,
            scope: RecordScope
        )>

        try withoutActuallyEscaping(next) { next in
            let handler = Ctx((next, record.filePath, record.isSystem, language?.rawValue, scope), api: lib.functions)
            let ctx = Unmanaged.passUnretained(handler).toOpaque()
            _ = try symbols.withContiguousMutableStorageIfAvailable { syms in
                _ = try relatedSymbols.withContiguousMutableStorageIfAvailable { relatedSyms in
                    _ = lib.record_reader_occurrences_of_symbols_apply_f(
                        reader, syms.baseAddress!, syms.count,
                        relatedSyms.baseAddress!, relatedSyms.count,
                        ctx
                    ) { ctx, occurrence -> Bool in
                        let ctx = Unmanaged<Ctx>.fromOpaque(ctx!).takeUnretainedValue()
                        guard let occ = IndexStore.createOccurrence(
                            from: occurrence,
                            recordPath: ctx.content.recordPath,
                            isSystem: ctx.content.isSystem,
                            language: ctx.content.language,
                            scope: ctx.content.scope,
                            api: ctx.api
                        ) else { return true }
                        do { return try ctx.content.next(occ) } catch {
                            ctx.error = error
                            return false
                        }
                    }
                    if let error = handler.error {
                        throw error
                    }
                }
            }
        }
    }

    /// Calls `next` for the occurrences of the record's symbols that satisfy `isIncluded`, and for the
    /// occurrences with a relation to a symbol that satisfies `isRelatedIncluded`, reading the record once.
    ///
    /// When no symbol satisfies either condition, no occurrence is read. Cheaper than reading every
    /// occurrence when few symbols are wanted, since the others are skipped inside libIndexStore.
    public func forEachOccurrences(
        for record: IndexStoreUnit.Dependency.Record,
        ofSymbolsWhere isIncluded: (IndexStoreSymbol) throws -> Bool,
        relatedToSymbolsWhere isRelatedIncluded: (IndexStoreSymbol) throws -> Bool = { _ in false },
        language: IndexStoreSymbol.Language? = nil,
        _ next: (IndexStoreOccurrence) throws -> Bool
    ) throws {
        guard let reader = try lib.throwsfy({ lib.record_reader_create(store, record.name, &$0) }) else {
            throw IndexStoreError.unableCreateRecordReader(record.name)
        }
        let scope = RecordScope(recordName: record.name)
        defer {
            scope.isAlive = false
            lib.record_reader_dispose(reader)
        }

        var symbols: [indexstore_symbol_t?] = []
        var relatedSymbols: [indexstore_symbol_t?] = []
        typealias SymbolCtx = Context<(
            isIncluded: (IndexStoreSymbol) throws -> Bool,
            isRelatedIncluded: (IndexStoreSymbol) throws -> Bool,
            scope: RecordScope,
            symbols: [indexstore_symbol_t?],
            relatedSymbols: [indexstore_symbol_t?]
        )>
        try withoutActuallyEscaping(isIncluded) { isIncluded in
            try withoutActuallyEscaping(isRelatedIncluded) { isRelatedIncluded in
                let handler = SymbolCtx((isIncluded, isRelatedIncluded, scope, [], []), api: lib.functions)
                let ctx = Unmanaged.passUnretained(handler).toOpaque()
                // Cached, so that each symbol stays valid until the reader is disposed: `nocache` reads every
                // symbol into one temporary, which the next symbol overwrites.
                _ = lib.record_reader_symbols_apply_f(reader, false, ctx) { ctx, symbol -> Bool in
                    let ctx = Unmanaged<SymbolCtx>.fromOpaque(ctx!).takeUnretainedValue()
                    let sym = IndexStore.createSymbol(from: symbol, scope: ctx.content.scope, api: ctx.api)
                    do {
                        if try ctx.content.isIncluded(sym) { ctx.content.symbols.append(symbol) }
                        if try ctx.content.isRelatedIncluded(sym) { ctx.content.relatedSymbols.append(symbol) }
                        return true
                    } catch {
                        ctx.error = error
                        return false
                    }
                }
                if let error = handler.error {
                    throw error
                }
                symbols = handler.content.symbols
                relatedSymbols = handler.content.relatedSymbols
            }
        }
        // Empty filters would select every occurrence.
        guard !symbols.isEmpty || !relatedSymbols.isEmpty else { return }
        try forEachOccurrences(
            reader: reader, record: record, scope: scope,
            symbols: &symbols, relatedSymbols: &relatedSymbols,
            language: language, next
        )
    }

    public func forEachOccurrences(
        for record: IndexStoreUnit.Dependency.Record,
        language: IndexStoreSymbol.Language? = nil,
        _ next: (IndexStoreOccurrence) throws -> Bool) throws {
        guard let reader = try lib.throwsfy({ lib.record_reader_create(store, record.name, &$0) }) else {
            throw IndexStoreError.unableCreateRecordReader(record.name)
        }
        let scope = RecordScope(recordName: record.name)
        defer {
            scope.isAlive = false
            lib.record_reader_dispose(reader)
        }
        typealias Ctx = Context<(
            next: (IndexStoreOccurrence) throws -> Bool,
            recordPath: String?,
            isSystem: Bool,
            language: UInt32?,
            scope: RecordScope
        )>

        try withoutActuallyEscaping(next) { next in
            let handler = Ctx((next, record.filePath, record.isSystem, language?.rawValue, scope), api: lib.functions)
            let ctx = Unmanaged.passUnretained(handler).toOpaque()
            _ = lib.record_reader_occurrences_apply_f(reader, ctx) { ctx, occurrence -> Bool in
                let ctx = Unmanaged<Ctx>.fromOpaque(ctx!).takeUnretainedValue()
                guard let occ = IndexStore.createOccurrence(
                    from: occurrence,
                    recordPath: ctx.content.recordPath,
                    isSystem: ctx.content.isSystem,
                    language: ctx.content.language,
                    scope: ctx.content.scope,
                    api: ctx.api
                ) else { return true }
                do { return try ctx.content.next(occ) } catch {
                    ctx.error = error
                    return false
                }
            }
            if let error = handler.error {
                throw error
            }
        }
    }

    /// Calls `next` for every relation of the occurrence.
    ///
    /// libIndexStore hands out each occurrence only for the duration of its callback, so this must be
    /// called from inside the `forEachOccurrences` callback that produced `occ`.
    public func forEachRelations(for occ: IndexStoreOccurrence, _ next: (IndexStoreRelation) throws -> Bool) rethrows {
        precondition(
            occ.isAccessible,
            "relations(for:) must be called inside the forEachOccurrences callback that produced the occurrence."
        )
        typealias Ctx = Context<(next: (IndexStoreRelation) throws -> Bool, scope: RecordScope?)>
        try withoutActuallyEscaping(next) { next in
            let handler = Ctx((next, occ.scope), api: lib.functions)
            let ctx = Unmanaged.passUnretained(handler).toOpaque()
            _ = lib.occurrence_relations_apply_f(occ.anchor, ctx) { ctx, relation -> Bool in
                let ctx = Unmanaged<Ctx>.fromOpaque(ctx!).takeUnretainedValue()
                let roles = IndexStoreOccurrence.Role(rawValue: ctx.api.symbol_relation_get_roles(relation))
                let symbol = IndexStore.createSymbol(
                    from: ctx.api.symbol_relation_get_symbol(relation),
                    scope: ctx.content.scope,
                    api: ctx.api
                )
                let rel = IndexStoreRelation(roles: roles, symbol: symbol)
                do { return try ctx.content.next(rel) } catch {
                    ctx.error = error
                    return false
                }
            }
            if let error = handler.error {
                throw error
            }
        }
    }

    // - MARK: Private

    private func createUnitReader(for unit: IndexStoreUnit) throws -> indexstore_unit_reader_t {
        let reader = unitReacherCacheLock.perform {
            unitReacherCache[unit]
        }

        if let reader {
            return reader
        }

        guard let reader = try lib.throwsfy({ lib.unit_reader_create(store, unit.name, &$0) }) else {
            throw IndexStoreError.unableCreateUnitReader(unit.name)
        }

        unitReacherCacheLock.perform {
            unitReacherCache[unit] = reader
        }

        return reader
    }

    private func _forEachUnits(_ next: (IndexStoreUnit) throws -> Bool) rethrows {
        typealias Ctx = Context<(IndexStoreUnit) throws -> Bool>
        try withoutActuallyEscaping(next) { next in
            let handler = Ctx(next, api: lib.functions)
            let ctx = Unmanaged.passUnretained(handler).toOpaque()
            _ = lib.store_units_apply_f(store, false.bit, ctx) { ctx, unitName -> Bool in
                let ctx = Unmanaged<Ctx>.fromOpaque(ctx!).takeUnretainedValue()
                let unit = IndexStoreUnit(name: unitName.toSwiftString())
                do { return try ctx.content(unit) } catch {
                    ctx.error = error
                    return false
                }
            }
            if let error = handler.error {
                throw error
            }
        }
    }

    private static func createUnitDependency(from dependency: indexstore_unit_dependency_t?, api: IndexStoreFunctions) -> IndexStoreUnit.Dependency {
        let name = api.unit_dependency_get_name(dependency).toSwiftString()
        let filePath = api.unit_dependency_get_filepath(dependency).toSwiftString()
        let isSystem = api.unit_dependency_is_system(dependency)
        let moduleName = api.unit_dependency_get_modulename(dependency).toSwiftString()
        func create<T>() -> IndexStoreUnit.Dependency.Content<T> {
            IndexStoreUnit.Dependency.Content(
                name: name,
                filePath: filePath,
                isSystem: isSystem,
                moduleName: moduleName,
                anchor: dependency
            )
        }
        switch api.unit_dependency_get_kind(dependency) {
        case INDEXSTORE_UNIT_DEPENDENCY_RECORD: return .record(create())
        case INDEXSTORE_UNIT_DEPENDENCY_UNIT: return .unit(create())
        case INDEXSTORE_UNIT_DEPENDENCY_FILE: return .file(create())
        default: fatalError("unreachable")
        }
    }

    private static func createSymbol(
        from symbol: indexstore_symbol_t?,
        language: UInt32? = nil,
        scope: RecordScope?,
        api: IndexStoreFunctions) -> IndexStoreSymbol {
        // Newer toolchains may emit kinds this library does not know yet.
        // Fall back instead of trapping so that reading a store never crashes.
        let symbolKind = IndexStoreSymbol.Kind(rawValue: api.symbol_get_kind(symbol).rawValue) ?? .unknown
        let symbolSubKind = IndexStoreSymbol.SubKind(rawValue: api.symbol_get_subkind(symbol).rawValue) ?? .none
        let symbolUsr = api.symbol_get_usr(symbol).toSwiftString()
        let symbolName = api.symbol_get_name(symbol).toSwiftString()
        let symbolLanguage = IndexStoreSymbol.Language(rawValue: language ?? api.symbol_get_language(symbol).rawValue)!
        return IndexStoreSymbol(
            usr: symbolUsr, name: symbolName,
            kind: symbolKind, subKind: symbolSubKind,
            language: symbolLanguage,
            properties: IndexStoreSymbol.Property(rawValue: UInt32(truncatingIfNeeded: api.symbol_get_properties(symbol))),
            roles: IndexStoreOccurrence.Role(rawValue: api.symbol_get_roles(symbol)),
            relatedRoles: IndexStoreOccurrence.Role(rawValue: api.symbol_get_related_roles(symbol)),
            anchor: symbol,
            scope: scope
        )
    }

    private static func createOccurrence(
        from occurrence: indexstore_occurrence_t?,
        recordPath: String?,
        isSystem: Bool,
        language: UInt32?,
        scope: RecordScope,
        api: IndexStoreFunctions
    ) -> IndexStoreOccurrence? {
        let symbol = api.occurrence_get_symbol(occurrence)
        let symbolLanguage = api.symbol_get_language(symbol).rawValue

        if let language, language != symbolLanguage {
            return nil
        }

        let symbolRoles = IndexStoreOccurrence.Role(rawValue: api.occurrence_get_roles(occurrence))
        let sym = IndexStore.createSymbol(
            from: symbol,
            language: language,
            scope: scope,
            api: api
        )
        var line: UInt32 = 0
        var column: UInt32 = 0
        api.occurrence_get_line_col(occurrence, &line, &column)
        let location = IndexStoreOccurrence.Location(
            path: recordPath, isSystem: isSystem,
            line: Int64(line), column: Int64(column)
        )
        scope.occurrenceGeneration &+= 1
        return IndexStoreOccurrence(
            roles: symbolRoles, symbol: sym, location: location,
            anchor: occurrence, scope: scope, generation: scope.occurrenceGeneration
        )
    }

    private func collect<T>(forEachFn: ((T) -> Bool) throws -> Void) rethrows -> [T] {
        var values: [T] = []
        try forEachFn { value in
            values.append(value)
            return true
        }
        return values
    }
}

extension LibIndexStore {

    fileprivate func throwsfy<T>(_ fn: (inout indexstore_error_t?) -> T) throws -> T {
        var error: indexstore_error_t?
        let ret = fn(&error)

        if let error = error {
            guard let desc = self.error_get_description(error) else {
                throw IndexStoreError.unableGetErrorDescription
            }
            throw IndexStoreError.internalError(String(cString: desc))
        }
        return ret
    }
}

extension Bool {
    fileprivate var bit: UInt32 {
        self ? 1 : 0
    }
}

extension indexstore_string_ref_t {
    /// Decodes the UTF-8 bytes, or returns `nil` when they are not valid UTF-8.
    fileprivate func toSwiftString() -> String? {
        guard let data else { return nil }
        let bytes = UnsafeBufferPointer(start: UnsafeRawPointer(data).assumingMemoryBound(to: UInt8.self), count: length)
        let string = String(decoding: bytes, as: UTF8.self)
        // Decoding replaces invalid bytes, so a result that differs from the bytes means they were invalid.
        // Names and USRs are usually ASCII, which is always valid.
        guard bytes.allSatisfy({ $0 < 0x80 }) || string.utf8.elementsEqual(bytes) else { return nil }
        return string
    }
}
