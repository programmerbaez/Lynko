import Foundation

let fm = FileManager.default
let dataDir = fm.temporaryDirectory.appendingPathComponent("lynko-persistence-test-\(UUID().uuidString)", isDirectory: true)
let inbox = dataDir.appendingPathComponent("Mail")
let settings = dataDir.appendingPathComponent("sites.json")

struct Site: Codable {
    let projectID: String
    let root: String
    let port: UInt16
    let php: String
    var name: String { URL(fileURLWithPath: root).lastPathComponent }
    init(root: String, port: UInt16, php: String, projectID: String = UUID().uuidString.lowercased()) {
        self.projectID = projectID; self.root = root; self.port = port; self.php = php
    }
}

@main
struct PersistenceTests {
    static func main() throws {
        defer { try? fm.removeItem(at: dataDir) }
        try fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let store = PersistenceStore.shared
        try store.open()

        let original = Site(root: "/tmp/Proyecto Uno", port: 8100, php: "php")
        let first = try store.importLegacySites([original])
        precondition(first.count == 1 && first[0].projectID == original.projectID, "migración limpia")

        let legacyReload = Site(root: original.root, port: original.port, php: original.php)
        let repeated = try store.importLegacySites([legacyReload])
        precondition(repeated[0].projectID == original.projectID, "migración repetida idempotente")

        let moved = Site(root: "/tmp/movido/Proyecto Uno", port: 8100, php: "php", projectID: original.projectID)
        let movedResult = try store.importLegacySites([moved])
        precondition(movedResult[0].projectID == original.projectID, "identidad estable al mover ruta")

        let sameNameA = Site(root: "/tmp/a/Proyecto", port: 8101, php: "php")
        let sameNameB = Site(root: "/tmp/b/Proyecto", port: 8102, php: "php")
        let duplicates = try store.importLegacySites([sameNameA, sameNameB])
        precondition(duplicates.count == 2 && duplicates[0].projectID != duplicates[1].projectID, "proyectos distintos con mismo nombre")

        try store.setPreference("test.preference", json: "{\"enabled\":true}")
        try store.importUserDefaults()

        let backup = dataDir.appendingPathComponent("backup.sqlite")
        _ = try store.backup(destination: backup)
        let backupValid = try PersistenceStore.validateDatabase(at: backup)
        precondition(backupValid, "integridad del respaldo")
        precondition(fm.fileExists(atPath: backup.appendingPathExtension("json").path), "metadatos de respaldo")
        try store.restoreBackup(backup, confirmed: true)
        try store.open()

        let corrupt = dataDir.appendingPathComponent("corrupt.sqlite")
        try Data("not sqlite".utf8).write(to: corrupt)
        let corruptValid = try PersistenceStore.validateDatabase(at: corrupt)
        precondition(!corruptValid, "rechazo de respaldo corrupto")

        print("OK: SQLite, migración repetida, UUID, movimiento, duplicados, preferencias y respaldo")
    }
}
