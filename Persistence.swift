import Foundation
import AppKit
import Security
import Darwin

// SQLite is supplied by macOS. The small C bridge avoids a third-party package.
private typealias SQLiteDB = OpaquePointer
@_silgen_name("sqlite3_open_v2") private func sqlite_open(_ filename: UnsafePointer<CChar>, _ db: UnsafeMutablePointer<SQLiteDB?>, _ flags: Int32, _ vfs: UnsafePointer<CChar>?) -> Int32
@_silgen_name("sqlite3_close_v2") private func sqlite_close(_ db: SQLiteDB?) -> Int32
@_silgen_name("sqlite3_exec") private func sqlite_exec(_ db: SQLiteDB?, _ sql: UnsafePointer<CChar>, _ callback: UnsafeRawPointer?, _ context: UnsafeMutableRawPointer?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
@_silgen_name("sqlite3_errmsg") private func sqlite_error(_ db: SQLiteDB?) -> UnsafePointer<CChar>
@_silgen_name("sqlite3_prepare_v2") private func sqlite_prepare(_ db: SQLiteDB?, _ sql: UnsafePointer<CChar>, _ bytes: Int32, _ statement: UnsafeMutablePointer<OpaquePointer?>, _ tail: UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> Int32
@_silgen_name("sqlite3_step") private func sqlite_step(_ statement: OpaquePointer?) -> Int32
@_silgen_name("sqlite3_column_text") private func sqlite_column_text(_ statement: OpaquePointer?, _ column: Int32) -> UnsafePointer<UInt8>?
@_silgen_name("sqlite3_finalize") private func sqlite_finalize(_ statement: OpaquePointer?) -> Int32
@_silgen_name("sqlite3_busy_timeout") private func sqlite_busy_timeout(_ db: SQLiteDB?, _ ms: Int32) -> Int32

private let sqliteOK: Int32 = 0
private let sqliteRow: Int32 = 100
private let sqliteDone: Int32 = 101

private func sqliteText(_ pointer: UnsafePointer<UInt8>) -> String {
    var bytes = [UInt8]()
    var cursor = pointer
    while cursor.pointee != 0 { bytes.append(cursor.pointee); cursor = cursor.advanced(by: 1) }
    return String(decoding: bytes, as: UTF8.self)
}

enum PersistenceError: Error, LocalizedError {
    case sqlite(String)
    case incompatible(Int)
    case invalidBackup
    case insufficientSpace
    var errorDescription: String? {
        switch self {
        case .sqlite(let message): return "SQLite: " + message
        case .incompatible(let version): return "La base pertenece a una versión futura del esquema (\(version))."
        case .invalidBackup: return "El respaldo no contiene una base Lynko íntegra."
        case .insufficientSpace: return "No hay espacio suficiente para completar el respaldo."
        }
    }
}

final class PersistenceStore {
    static let shared = PersistenceStore()
    private let lock = NSRecursiveLock()
    private var db: SQLiteDB?
    private(set) var databaseURL: URL = dataDir.appendingPathComponent("lynko.sqlite")
    private let schemaVersion = 2

    private init() {}

    func open() throws {
        lock.lock(); defer { lock.unlock() }
        if db != nil { return }
        try fm.createDirectory(at: dataDir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dataDir.path)
        var handle: SQLiteDB?
        let result = databaseURL.path.withCString { sqlite_open($0, &handle, 0x00000002 | 0x00000004, nil) }
        guard result == sqliteOK, let handle else {
            throw PersistenceError.sqlite("No se pudo abrir la base de datos (código \(result)).")
        }
        db = handle
        _ = sqlite_busy_timeout(handle, 5000)
        try execute("PRAGMA journal_mode=WAL;")
        try execute("PRAGMA foreign_keys=ON;")
        try execute("PRAGMA synchronous=FULL;")
        try migrate()
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: databaseURL.path)
    }

    deinit { if let db { _ = sqlite_close(db) } }

    private func execute(_ sql: String) throws {
        guard let db else { throw PersistenceError.sqlite("Base no inicializada.") }
        var error: UnsafeMutablePointer<CChar>?
        let code = sql.withCString { sqlite_exec(db, $0, nil, nil, &error) }
        guard code == sqliteOK else {
            let message = error.map { String(cString: $0) } ?? String(cString: sqlite_error(db))
            if let error { free(error) }
            throw PersistenceError.sqlite(message)
        }
    }

    private func scalar(_ sql: String) throws -> String? {
        guard let db else { throw PersistenceError.sqlite("Base no inicializada.") }
        var statement: OpaquePointer?
        let code = sql.withCString { sqlite_prepare(db, $0, -1, &statement, nil) }
        guard code == sqliteOK, let statement else { throw PersistenceError.sqlite(String(cString: sqlite_error(db))) }
        defer { _ = sqlite_finalize(statement) }
        let step = sqlite_step(statement)
        guard step == sqliteRow else {
            if step == sqliteDone { return nil }
            throw PersistenceError.sqlite(String(cString: sqlite_error(db)))
        }
        guard let value = sqlite_column_text(statement, 0) else { return nil }
        return sqliteText(value)
    }

    private func migrate() throws {
        let current = Int(try scalar("PRAGMA user_version;") ?? "0") ?? 0
        guard current <= schemaVersion else { throw PersistenceError.incompatible(current) }
        if current < 1 {
        try execute("BEGIN IMMEDIATE;")
        do {
            try execute("""
            CREATE TABLE projects(
              id TEXT PRIMARY KEY NOT NULL,
              root TEXT NOT NULL UNIQUE,
              name TEXT NOT NULL,
              port INTEGER NOT NULL,
              php TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            );
            CREATE TABLE project_preferences(
              project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
              key TEXT NOT NULL, value TEXT NOT NULL,
              PRIMARY KEY(project_id,key)
            );
            CREATE TABLE runtimes(
              id TEXT PRIMARY KEY, kind TEXT NOT NULL, version TEXT NOT NULL,
              path TEXT NOT NULL, metadata TEXT NOT NULL DEFAULT '{}'
            );
            CREATE TABLE services(
              id TEXT PRIMARY KEY, kind TEXT NOT NULL, configuration TEXT NOT NULL,
              updated_at TEXT NOT NULL
            );
            CREATE TABLE ports(
              project_id TEXT REFERENCES projects(id) ON DELETE CASCADE,
              service TEXT NOT NULL, port INTEGER NOT NULL,
              PRIMARY KEY(project_id,service), UNIQUE(port)
            );
            CREATE TABLE preferences(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE operations(
              id TEXT PRIMARY KEY, occurred_at TEXT NOT NULL, level TEXT NOT NULL,
              component TEXT NOT NULL, operation TEXT NOT NULL, project_id TEXT,
              message TEXT NOT NULL, exit_code INTEGER, diagnostics TEXT NOT NULL DEFAULT '{}'
            );
            CREATE TABLE migration_history(
              version INTEGER PRIMARY KEY, name TEXT NOT NULL, completed_at TEXT NOT NULL,
              result TEXT NOT NULL
            );
            CREATE TABLE backup_history(
              id TEXT PRIMARY KEY, path TEXT NOT NULL, created_at TEXT NOT NULL,
              app_version TEXT NOT NULL, schema_version INTEGER NOT NULL,
              size_bytes INTEGER NOT NULL, verified INTEGER NOT NULL
            );
            PRAGMA user_version=1;
            """)
            try execute("INSERT INTO migration_history(version,name,completed_at,result) VALUES(1,'initial-schema','\(ISO8601DateFormatter().string(from:Date()))','ok');")
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
        }
        if current == 1 { try backupBeforeMigration(to: 2) }
        let latest = Int(try scalar("PRAGMA user_version;") ?? "0") ?? 0
        if latest < 2 {
            try execute("BEGIN IMMEDIATE;")
            do {
                try execute("""
                CREATE TABLE mail_metadata(
                  id TEXT PRIMARY KEY NOT NULL,
                  project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
                  subject TEXT NOT NULL, sender TEXT NOT NULL, recipient TEXT NOT NULL,
                  received_at REAL NOT NULL, file_path TEXT NOT NULL, is_read INTEGER NOT NULL DEFAULT 0
                );
                CREATE INDEX mail_metadata_project_time ON mail_metadata(project_id,received_at);
                PRAGMA user_version=2;
                """)
                let migrationName = quote("mail-metadata")
                let migrationDate = quote(ISO8601DateFormatter().string(from: Date()))
                let migrationResult = quote("ok")
                try execute("INSERT INTO migration_history(version,name,completed_at,result) VALUES(2,\(migrationName),\(migrationDate),\(migrationResult));")
                try execute("COMMIT;")
            } catch {
                try? execute("ROLLBACK;")
                throw error
            }
        }
    }

    private func backupBeforeMigration(to version: Int) throws {
        try execute("PRAGMA wal_checkpoint(FULL);")
        let folder = dataDir.appendingPathComponent("Backups", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = folder.appendingPathComponent("pre-migration-v" + String(version) + "-" + String(Int(Date().timeIntervalSince1970)) + "-" + UUID().uuidString + ".sqlite")
        try fm.copyItem(at: databaseURL, to: target)
        guard try PersistenceStore.validateDatabase(at: target) else {
            try? fm.removeItem(at: target)
            throw PersistenceError.invalidBackup
        }
        let metadata = ["format": "lynko-pre-migration", "sourceSchemaVersion": String(version - 1),
                        "createdAt": ISO8601DateFormatter().string(from: Date()), "containsKeychainSecrets": "false"]
        let data = try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: target.appendingPathExtension("json"), options: .atomic)
    }

    private func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }

    func importLegacySites(_ sites: [Site]) throws -> [Site] {
        lock.lock(); defer { lock.unlock() }
        try openIfNeeded()
        try execute("BEGIN IMMEDIATE;")
        do {
            var result = [Site]()
            for site in sites {
                let root = URL(fileURLWithPath: site.root).standardizedFileURL.path
                let existing = try scalar("SELECT id FROM projects WHERE root=\(quote(root)) LIMIT 1;")
                let id = existing ?? site.projectID
                let now = quote(ISO8601DateFormatter().string(from: Date()))
                try execute("""
                INSERT INTO projects(id,root,name,port,php,created_at,updated_at)
                VALUES(\(quote(id)),\(quote(root)),\(quote(site.name)),\(site.port),\(quote(site.php)),\(now),\(now))
                ON CONFLICT(id) DO UPDATE SET root=excluded.root,name=excluded.name,port=excluded.port,php=excluded.php,updated_at=excluded.updated_at;
                """)
                result.append(Site(root: root, port: site.port, php: site.php, projectID: id))
            }
            try execute("COMMIT;")
            return result
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func openIfNeeded() throws { if db == nil { try open() } }

    func importUserDefaults() throws {
        lock.lock(); defer { lock.unlock() }
        try openIfNeeded()
        if try scalar("SELECT value FROM preferences WHERE key='migration.userdefaults.v1' LIMIT 1;") != nil { return }
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() {
            if key.range(of: "(password|token|secret|credential)", options: .caseInsensitive) != nil { continue }
            guard let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) else { continue }
            let envelope: [String: String] = ["format": "plist-base64", "value": data.base64EncodedString()]
            guard let encoded = try? JSONSerialization.data(withJSONObject: envelope),
                  let json = String(data: encoded, encoding: .utf8) else { continue }
            try setPreference("legacy." + key, json: json)
        }
        try setPreference("migration.userdefaults.v1", json: "{\"completed\":true}")
    }

    func setPreference(_ key: String, json: String) throws {
        lock.lock(); defer { lock.unlock() }
        try openIfNeeded()
        try execute("INSERT INTO preferences(key,value) VALUES(\(quote(key)),\(quote(json))) ON CONFLICT(key) DO UPDATE SET value=excluded.value;")
    }

    func record(level: String, component: String, operation: String, projectID: String? = nil,
                message: String, exitCode: Int32? = nil, diagnostics: String = "{}") {
        lock.lock(); defer { lock.unlock() }
        do {
            try openIfNeeded()
            let id = UUID().uuidString.lowercased()
            let date = quote(ISO8601DateFormatter().string(from: Date()))
            try execute("INSERT INTO operations(id,occurred_at,level,component,operation,project_id,message,exit_code,diagnostics) VALUES(\(quote(id)),\(date),\(quote(level)),\(quote(component)),\(quote(operation)),\(projectID.map(quote) ?? "NULL"),\(quote(message)),\(exitCode.map { String($0) } ?? "NULL"),\(quote(diagnostics)));")
            try execute("DELETE FROM operations WHERE rowid NOT IN (SELECT rowid FROM operations ORDER BY occurred_at DESC LIMIT 10000);")
        } catch { NSLog("Lynko persistence log failure: %@", error.localizedDescription) }
    }

    func backup(destination: URL) throws -> URL {
        lock.lock(); defer { lock.unlock() }
        try openIfNeeded()
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let values = try destination.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey])
        let sourceSize = ((try? fm.attributesOfItem(atPath: databaseURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
        if let free = values.volumeAvailableCapacity, Int64(free) < sourceSize * 2 + 1_048_576 {
            throw PersistenceError.insufficientSpace
        }
        try execute("PRAGMA wal_checkpoint(FULL);")
        let target = destination.path
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).sqlite")
        try fm.copyItem(at: databaseURL, to: temporary)
        let check = try PersistenceStore.validateDatabase(at: temporary)
        guard check else { try? fm.removeItem(at: temporary); throw PersistenceError.invalidBackup }
        try fm.moveItem(at: temporary, to: destination)
        let metadata = [
            "format": "lynko-backup-v1",
            "createdAt": ISO8601DateFormatter().string(from: Date()),
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            "schemaVersion": String(schemaVersion),
            "containsKeychainSecrets": "false"
        ]
        let data = try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: destination.appendingPathExtension("json"), options: .atomic)
        let size = ((try? fm.attributesOfItem(atPath: destination.path)[.size]) as? NSNumber)?.int64Value ?? 0
        let backupID = UUID().uuidString.lowercased()
        let created = quote(ISO8601DateFormatter().string(from: Date()))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        try execute("INSERT INTO backup_history(id,path,created_at,app_version,schema_version,size_bytes,verified) VALUES(\(quote(backupID)),\(quote(target)),\(created),\(quote(version)),\(schemaVersion),\(size),1);")
        record(level: "info", component: "backup", operation: "create", message: "Respaldo SQLite verificado; no incluye secretos del Keychain.")
        return destination
    }

    static func validateDatabase(at url: URL) throws -> Bool {
        var handle: SQLiteDB?
        let code = url.path.withCString { sqlite_open($0, &handle, 0x00000001, nil) }
        guard code == sqliteOK, let handle else { return false }
        defer { _ = sqlite_close(handle) }
        var statement: OpaquePointer?
        let prepared = "PRAGMA integrity_check;".withCString { sqlite_prepare(handle, $0, -1, &statement, nil) }
        guard prepared == sqliteOK, let statement else { return false }
        defer { _ = sqlite_finalize(statement) }
        guard sqlite_step(statement) == sqliteRow, let text = sqlite_column_text(statement, 0) else { return false }
        return String(cString: text) == "ok"
    }

    static func storedSchemaVersion(at url: URL) -> Int? {
        var handle: SQLiteDB?
        let code = url.path.withCString { sqlite_open($0, &handle, 0x00000001, nil) }
        guard code == sqliteOK, let handle else { return nil }
        defer { _ = sqlite_close(handle) }
        var statement: OpaquePointer?
        let prepared = "PRAGMA user_version;".withCString { sqlite_prepare(handle, $0, -1, &statement, nil) }
        guard prepared == sqliteOK, let statement else { return nil }
        defer { _ = sqlite_finalize(statement) }
        guard sqlite_step(statement) == sqliteRow, let value = sqlite_column_text(statement, 0) else { return nil }
        return Int(sqliteText(value))
    }

    func restoreBackup(_ backup: URL, confirmed: Bool) throws {
        guard confirmed else { return }
        guard try Self.validateDatabase(at: backup),
              let backupVersion = Self.storedSchemaVersion(at: backup),
              backupVersion <= schemaVersion else { throw PersistenceError.invalidBackup }
        lock.lock(); defer { lock.unlock() }
        try openIfNeeded()
        try execute("PRAGMA wal_checkpoint(TRUNCATE);")
        let safety = dataDir.appendingPathComponent("lynko-pre-restore-" + String(Int(Date().timeIntervalSince1970)) + "-" + UUID().uuidString + ".sqlite")
        if fm.fileExists(atPath: databaseURL.path) { try fm.copyItem(at: databaseURL, to: safety) }
        if let db { _ = sqlite_close(db); self.db = nil }
        try? fm.removeItem(at: URL(fileURLWithPath: databaseURL.path + "-wal"))
        try? fm.removeItem(at: URL(fileURLWithPath: databaseURL.path + "-shm"))
        let staged = dataDir.appendingPathComponent(".restore-\(UUID().uuidString).sqlite")
        try fm.copyItem(at: backup, to: staged)
        _ = try fm.replaceItemAt(databaseURL, withItemAt: staged, backupItemName: nil, options: [])
        try open()
        record(level: "warning", component: "backup", operation: "restore", message: "Base restaurada; copia previa conservada.")
    }
}

final class LynkoKeychain {
    static let shared = LynkoKeychain()
    private let service = LynkoIdentity.bundleID
    private init() {}

    func store(_ secret: Data, account: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            let update = [kSecValueData as String: secret]
            let code = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            guard code == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(code)) }
        } else if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = secret
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let code = SecItemAdd(item as CFDictionary, nil)
            guard code == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(code)) }
        } else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    func read(account: String) throws -> Data? {
        return try read(account: account, from: service)
    }

    private func read(account: String, from service: String) throws -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return result as? Data
    }

    func migrateLegacyCredentials(in root: URL) -> [String] {
        var failures = [String]()
        let files: [(String, URL)] = [
            ("mysql.password", root.appendingPathComponent("mysql/password")),
            ("mysql.admin", root.appendingPathComponent("mysql/admin")),
            ("postgres.password", root.appendingPathComponent("postgres/password")),
            ("redis.password", root.appendingPathComponent("redis/password"))
        ]
        // Copy known historical Keychain entries first, even if the files
        // have already been removed. Confirm the new entry; keep the original.
        let accounts = files.map { $0.0 } + ["mysql", "postgres", "redis"].map { $0 + ".laravel-password" }
        for account in accounts {
            do {
                if try read(account: account) == nil,
                   let old = try read(account: account, from: LynkoIdentity.previousBundleID) {
                    try store(old, account: account)
                    guard try read(account: account) == old else {
                        throw NSError(domain: NSOSStatusErrorDomain, code: Int(errSecInternalComponent))
                    }
                }
            } catch { failures.append(account) }
        }
        for (account, url) in files where fm.fileExists(atPath: url.path) {
            do {
                if try read(account: account) == nil { try store(Data(contentsOf: url), account: account) }
            } catch { failures.append(account) }
        }
        for service in ["mysql", "postgres", "redis"] {
            let env = root.appendingPathComponent(service).appendingPathComponent("laravel.env")
            guard let text = try? String(contentsOf: env, encoding: .utf8) else { continue }
            for line in text.split(whereSeparator: \.isNewline) {
                let pair = line.split(separator: "=", maxSplits: 1)
                guard pair.count == 2, pair[0].hasSuffix("_PASSWORD") else { continue }
                let account = service + ".laravel-password"
                do { if try read(account: account) == nil { try store(Data(pair[1].utf8), account: account) } }
                catch { failures.append(account) }
            }
        }
        return Array(Set(failures)).sorted()
    }

    func delete(account: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}

enum LynkoLog {
    static func write(_ level: String, component: String, operation: String,
                      projectID: String? = nil, message: String, exitCode: Int32? = nil) {
        let safe = message.replacingOccurrences(of: #"(?i)(password|token|secret|authorization)\s*[:=]\s*\S+"#,
                                                with: "$1=[REDACTED]", options: .regularExpression)
        PersistenceStore.shared.record(level: level, component: component, operation: operation,
                                       projectID: projectID, message: safe, exitCode: exitCode)
    }
}

enum LynkoSecurityAudit {
    static func inspect() -> [String] {
        var findings = [String]()
        let checked = [dataDir, inbox, dataDir.appendingPathComponent("lynko.sqlite"), settings,
                       dataDir.appendingPathComponent("Runtimes"),
                       dataDir.appendingPathComponent("mysql"), dataDir.appendingPathComponent("postgres"),
                       dataDir.appendingPathComponent("redis"),
                       dataDir.appendingPathComponent("mysql/password"), dataDir.appendingPathComponent("mysql/admin"),
                       dataDir.appendingPathComponent("postgres/password"), dataDir.appendingPathComponent("redis/password"),
                       dataDir.appendingPathComponent("mysql/laravel.env"), dataDir.appendingPathComponent("postgres/laravel.env"),
                       dataDir.appendingPathComponent("redis/laravel.env")]
        for url in checked where fm.fileExists(atPath: url.path) {
            if let attributes = try? fm.attributesOfItem(atPath: url.path),
               let permissions = attributes[.posixPermissions] as? NSNumber,
               permissions.intValue & 0o077 != 0 {
                findings.append("Permisos amplios: " + url.lastPathComponent)
            }
        }
        for relative in ["mysql/password", "mysql/admin", "postgres/password", "redis/password",
                        "mysql/laravel.env", "postgres/laravel.env", "redis/laravel.env"] {
            if fm.fileExists(atPath: dataDir.appendingPathComponent(relative).path) {
                findings.append("Credencial heredada en archivo: " + relative + " (no eliminada)")
            }
        }
        return findings
    }
}
