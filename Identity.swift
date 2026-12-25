import Foundation
import Darwin

enum LynkoIdentity {
    static let bundleID = "dev.baez.Lynko"
    static let previousBundleID = "dev.baez.Faro"
    private static let marker = ".lynko-migrated-from-faro"
    private static func failure(_ message: String) -> NSError {
        NSError(domain: bundleID, code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    // Do not copy/merge databases or discard WAL, credentials, certificates, or mail.
    // A move within Application Support keeps the directory and all file identities intact.
    static func migrateStorage(in support: URL, checkStopped: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let old = support.appendingPathComponent("Faro", isDirectory: true)
        let new = support.appendingPathComponent("Lynko", isDirectory: true)
        func type(_ url: URL) throws -> FileAttributeType? {
            do { return try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType }
            catch let error as NSError where error.domain == NSCocoaErrorDomain &&
                (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError) { return nil }
        }
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        let oldType = try type(old)
        let newType = try type(new)
        guard newType == nil || newType == .typeDirectory else {
            throw failure("La ubicación Lynko no es una carpeta normal. Revisa Application Support.")
        }
        if oldType == .typeSymbolicLink {
            guard newType == .typeDirectory,
                  old.resolvingSymlinksInPath().standardizedFileURL.path ==
                    new.resolvingSymlinksInPath().standardizedFileURL.path else {
                throw failure("El enlace histórico Faro no apunta a la carpeta Lynko. No se modificaron los datos.")
            }
            return
        }
        guard oldType == nil || oldType == .typeDirectory else {
            throw failure("La ubicación histórica Faro no es una carpeta normal.")
        }
        if oldType != nil && newType != nil {
            throw failure("Existen dos carpetas de datos independientes, Faro y Lynko. Haz respaldo de ambas y resuelve el conflicto antes de iniciar. No se fusionaron ni sobrescribieron.")
        }
        if oldType == .typeDirectory {
            try checkStopped(old)
            let flag = old.appendingPathComponent(marker)
            if try type(flag) == nil {
                try Data("Lynko identity migration v1\n".utf8).write(to: flag, options: .withoutOverwriting)
            } else if try type(flag) != .typeRegular {
                throw failure("Marcador de migración inesperado. No se movieron los datos.")
            }
            try fm.moveItem(at: old, to: new)
        } else if newType == nil {
            try fm.createDirectory(at: new, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            return
        }
        // Keep an alias for historical absolute paths, runtimes compiled against
        // the old prefix, and rollback to an older binary. Recover after interruption.
        if try type(new.appendingPathComponent(marker)) == .typeRegular {
            try fm.createSymbolicLink(atPath: old.path, withDestinationPath: new.path)
        }
    }

    static func requireStoppedServices(at old: URL) throws {
        for name in ["mysql/service.pid", "mysql/mysql.pid", "postgres/service.pid",
                     "postgres/data/postmaster.pid", "redis/service.pid"] {
            let file = old.appendingPathComponent(name)
            guard let contents = try? String(contentsOf: file, encoding: .utf8),
                  let first = contents.split(whereSeparator: \.isWhitespace).first,
                  let pid = Int32(first), pid > 1 else { continue }
            // A live PID is only a reason to pause migration, never to kill it.
            if Darwin.kill(pid, 0) == 0 || errno == EPERM {
                throw failure("Hay un PID activo asociado a " + name + ". Detén los servicios y vuelve a abrir Lynko. No se terminó ningún proceso.")
            }
        }
    }

    static func migratedRuntimePath(_ path: String, in support: URL) -> String {
        let old = support.appendingPathComponent("Faro/Runtimes").path + "/"
        guard path.hasPrefix(old) else { return path }
        return support.appendingPathComponent("Lynko/Runtimes").path + "/" + String(path.dropFirst(old.count))
    }

    // Copy persistent preferences once, without overwriting values already set
    // by the new installation. Retain the old preference domain for rollback.
    static func migratePreferences(_ defaults: UserDefaults = .standard, in support: URL,
                                   from oldDomain: String = previousBundleID,
                                   to newDomain: String = bundleID) throws {
        let migrationKey = "migration.identity.lynko.v1"
        let current = defaults.persistentDomain(forName: newDomain) ?? [:]
        if current[migrationKey] as? Bool == true { return }
        let legacy = defaults.persistentDomain(forName: oldDomain) ?? [:]
        var next = current
        for (key, value) in legacy {
            let newKey = key == "NSWindow Frame FaroMain" ? "NSWindow Frame LynkoMain" : key
            if next[newKey] == nil { next[newKey] = value }
        }
        for key in ["php", "nodePath"] {
            if let path = next[key] as? String { next[key] = migratedRuntimePath(path, in: support) }
        }
        next[migrationKey] = true
        defaults.setPersistentDomain(next, forName: newDomain)
        guard defaults.synchronize() else { throw failure("No se pudieron guardar las preferencias migradas. Las anteriores permanecen intactas.") }
    }
}
