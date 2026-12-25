import Foundation

@main
enum IdentityTests {
    static func main() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("lynko-identity-\(UUID())")
        defer { try? fm.removeItem(at: temp) }
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        let clean = temp.appendingPathComponent("clean")
        try LynkoIdentity.migrateStorage(in: clean, checkStopped: { _ in fatalError("fresh install") })
        precondition(fm.fileExists(atPath: clean.appendingPathComponent("Lynko").path))
        precondition(!fm.fileExists(atPath: clean.appendingPathComponent("Faro").path))
        let support = temp.appendingPathComponent("Datos de Andrés")
        let old = support.appendingPathComponent("Faro")
        let new = support.appendingPathComponent("Lynko")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        for file in ["sites.json", "lynko.sqlite", "lynko.sqlite-wal", "Mail/correo.eml",
                     "mysql/password", "Runtimes/php/8.4.1/bin/php", "tls/caddy/root.crt"] {
            let url = old.appendingPathComponent(file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url)
        }
        var verified = false
        try LynkoIdentity.migrateStorage(in: support, checkStopped: { url in
            precondition(url.path == old.path); verified = true
        })
        precondition(verified)
        let oldType = try fm.attributesOfItem(atPath: old.path)[.type] as? FileAttributeType
        precondition(oldType == .typeSymbolicLink)
        let value = try String(contentsOf: new.appendingPathComponent("Mail/correo.eml"))
        precondition(value == "Mail/correo.eml")
        precondition(fm.fileExists(atPath: new.appendingPathComponent("lynko.sqlite-wal").path))
        precondition(fm.fileExists(atPath: old.appendingPathComponent("Runtimes/php/8.4.1/bin/php").path))
        try LynkoIdentity.migrateStorage(in: support, checkStopped: { _ in fatalError("repeated migration") })
        try fm.removeItem(at: old) // simulate interruption after rename, before alias
        try LynkoIdentity.migrateStorage(in: support, checkStopped: { _ in fatalError("already moved") })
        precondition(fm.fileExists(atPath: old.appendingPathComponent("sites.json").path))
        let runtime = old.appendingPathComponent("Runtimes/php/8.4.1/bin/php").path
        precondition(LynkoIdentity.migratedRuntimePath(runtime, in: support) == new.appendingPathComponent("Runtimes/php/8.4.1/bin/php").path)
        precondition(LynkoIdentity.migratedRuntimePath("/opt/local/bin/php84", in: support) == "/opt/local/bin/php84")
        let conflict = temp.appendingPathComponent("conflict")
        for name in ["Faro", "Lynko"] { try fm.createDirectory(at: conflict.appendingPathComponent(name), withIntermediateDirectories: true) }
        do { try LynkoIdentity.migrateStorage(in: conflict, checkStopped: { _ in }); fatalError("must reject conflict") }
        catch { precondition(fm.fileExists(atPath: conflict.appendingPathComponent("Faro").path)) }
        let running = temp.appendingPathComponent("running")
        try fm.createDirectory(at: running.appendingPathComponent("Faro/mysql"), withIntermediateDirectories: true)
        try String(ProcessInfo.processInfo.processIdentifier).write(to: running.appendingPathComponent("Faro/mysql/service.pid"), atomically: true, encoding: .utf8)
        do { try LynkoIdentity.migrateStorage(in: running, checkStopped: LynkoIdentity.requireStoppedServices); fatalError("must reject live PID") }
        catch { precondition(!fm.fileExists(atPath: running.appendingPathComponent("Lynko").path)) }
        let oldDomain = "dev.baez.tests.legacy." + UUID().uuidString
        let newDomain = "dev.baez.tests.lynko." + UUID().uuidString
        let defaults = UserDefaults.standard
        defer { defaults.removePersistentDomain(forName: oldDomain); defaults.removePersistentDomain(forName: newDomain) }
        defaults.setPersistentDomain(["php": runtime, "glass": true, "mailAssignments": ["mail": "/project"],
                                      "NSWindow Frame FaroMain": "1 2 3 4"], forName: oldDomain)
        defaults.setPersistentDomain(["glass": false], forName: newDomain)
        try LynkoIdentity.migratePreferences(defaults, in: support, from: oldDomain, to: newDomain)
        let prefs = defaults.persistentDomain(forName: newDomain) ?? [:]
        precondition(prefs["php"] as? String == new.appendingPathComponent("Runtimes/php/8.4.1/bin/php").path)
        precondition(prefs["glass"] as? Bool == false)
        precondition(prefs["NSWindow Frame LynkoMain"] as? String == "1 2 3 4")
        precondition((prefs["mailAssignments"] as? [String: String])?["mail"] == "/project")
        precondition(defaults.persistentDomain(forName: oldDomain)?["php"] as? String == runtime)
        var changed = prefs
        changed.removeValue(forKey: "php")
        defaults.setPersistentDomain(changed, forName: newDomain)
        try LynkoIdentity.migratePreferences(defaults, in: support, from: oldDomain, to: newDomain)
        precondition(defaults.persistentDomain(forName: newDomain)?["php"] == nil)
        print("OK: identidad, traslado, recuperación, conflicto, ruta, PID activo y preferencias")
    }
}
