import SwiftUI
import AppKit
import Darwin
import UniformTypeIdentifiers

// P05 builds on Tools.shared. It deliberately does not own Process instances:
// Tools remains the sole process supervisor for long-running services.

enum ManagedServiceKind: String, CaseIterable, Identifiable {
    case mysql, postgres, redis, caddy, smtp, php, node, queue, scheduler, debugger, tunnel
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mysql: return "MySQL"
        case .postgres: return "PostgreSQL"
        case .redis: return "Redis"
        case .caddy: return "Caddy / HTTPS"
        case .smtp: return "SMTP local"
        case .php: return "PHP"
        case .node: return "Node.js"
        case .queue: return "Colas Laravel"
        case .scheduler: return "Scheduler Laravel"
        case .debugger: return "Depurador"
        case .tunnel: return "Túneles Cloudflare"
        }
    }
    var port: Int? {
        switch self {
        case .mysql: return 13306
        case .postgres: return 15432
        case .redis: return 16379
        case .caddy: return 18443
        case .smtp: return 1025
        default: return nil
        }
    }
    var processKeys: [String] {
        switch self {
        case .mysql: return ["mysql"]
        case .postgres: return ["postgres"]
        case .redis: return ["redis"]
        case .caddy: return ["https"]
        case .smtp: return []
        case .php: return []
        case .node: return []
        case .queue: return []
        case .scheduler: return []
        case .debugger: return []
        case .tunnel: return []
        }
    }
    var dataPath: String? {
        switch self {
        case .mysql, .postgres, .redis: return local(rawValue).path
        case .caddy: return local("tls").path
        default: return nil
        }
    }
    var executableNames: [String] {
        switch self {
        case .mysql: return ["mysqld"]
        case .postgres: return ["postgres", "pg_ctl"]
        case .redis: return ["redis-server"]
        case .caddy: return ["caddy"]
        case .smtp: return []
        case .php: return ["php"]
        case .node: return ["node"]
        case .queue, .scheduler: return ["php"]
        case .debugger: return []
        case .tunnel: return ["cloudflared"]
        }
    }
}

struct ServiceInspection: Identifiable {
    var id: String { kind.rawValue }
    let kind: ManagedServiceKind
    let version: String
    let executable: String
    let architecture: String
    let installation: String
    let dataPath: String?
    let processState: String
    let uptime: TimeInterval?
    let lastError: String?
}

enum ServiceInspector {
    static func find(_ names: [String]) -> String? {
        let roots = ["/opt/local/bin", "/opt/local/sbin", "/opt/local/lib/mysql8/bin",
                     "/opt/local/lib/postgresql16/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        for root in roots {
            for name in names {
                let path = URL(fileURLWithPath: root).appendingPathComponent(name).path
                if fm.isExecutableFile(atPath: path) { return path }
            }
        }
        return nil
    }
    static func run(_ executable: String, _ args: [String]) -> String {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = args
        task.standardOutput = pipe
        task.standardError = pipe
        task.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = toolPath
        task.environment = env
        do {
            try task.run()
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while task.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.025)
            }
            if task.isRunning {
                task.terminate()
                task.waitUntilExit()
                return "diagnóstico agotó el tiempo"
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard task.terminationStatus == 0 else { return "no disponible" }
            return String(decoding: data, as: UTF8.self).components(separatedBy: .newlines).first ?? ""
        } catch { return "no disponible" }
    }
    static func inspect(_ kind: ManagedServiceKind, tools: Tools, smtpHealthy: Bool) -> ServiceInspection {
        let key = kind.processKeys.first ?? ""
        let path = find(kind.executableNames) ?? ""
        let versionArgs: [String] = kind == .mysql ? ["--version"] :
            (kind == .postgres ? ["--version"] : (kind == .redis ? ["--version"] :
            (kind == .caddy ? ["version"] : ["--version"])))
        let version = path.isEmpty ? "No detectado" : run(path, versionArgs)
        let arch = path.isEmpty ? "—" : run("/usr/bin/file", ["-b", path])
        let state = key.isEmpty ? (kind == .smtp ? (smtpHealthy ? "healthy" : "degraded") : "gestionado por proyecto") : tools.state(key)
        return ServiceInspection(kind: kind, version: version, executable: path,
            architecture: arch, installation: path.hasPrefix("/opt/local/") ? "MacPorts" : (path.isEmpty ? "No detectada" : "Manual / sistema"),
            dataPath: kind.dataPath, processState: state,
            uptime: key.isEmpty ? nil : tools.startedAt[key].map { Date().timeIntervalSince($0) },
            lastError: key.isEmpty ? nil : tools.lastErrors[key])
    }
}

enum ProjectDatabaseEngine: String, CaseIterable, Identifiable, Codable {
    case mysql, postgres, redis
    var id: String { rawValue }
    var label: String { self == .mysql ? "MySQL / MariaDB" : (self == .postgres ? "PostgreSQL" : "Redis") }
    var defaultPort: String { self == .mysql ? "13306" : (self == .postgres ? "15432" : "16379") }
}
struct ProjectDatabaseProfile: Codable {
    var engine: ProjectDatabaseEngine = .mysql
    var database = ""
    var username = ""
    var host = "127.0.0.1"
    var port = "13306"
    static func key(_ id: String) -> String { "database.profile." + id }
    static func load(_ id: String) -> ProjectDatabaseProfile {
        guard let data = UserDefaults.standard.data(forKey: key(id)),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }
    func save(_ id: String) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: Self.key(id))
    }
}

struct DatabaseBackupRecord: Codable, Identifiable {
    let id: UUID
    let filename: String
    let engine: String
    let project: String
    let createdAt: Date
    let byteCount: Int64
    let checksum: String
    var url: URL { Self.folder.appendingPathComponent(filename) }
    static var folder: URL { local("DatabaseBackups") }
}

enum DatabaseBackupCatalog {
    static func records() -> [DatabaseBackupRecord] {
        guard let urls = try? fm.contentsOfDirectory(at: DatabaseBackupRecord.folder,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey], options: [.skipsHiddenFiles]) else { return [] }
        return urls.filter { $0.pathExtension == "sql" || $0.pathExtension == "dump" }
            .compactMap { url in
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey]),
                      let size = values.fileSize else { return nil }
                let meta = url.appendingPathExtension("json")
                guard let data = try? Data(contentsOf: meta),
                      let record = try? JSONDecoder().decode(DatabaseBackupRecord.self, from: data),
                      record.filename == url.lastPathComponent,
                      record.byteCount == Int64(size) else { return nil }
                return record
            }.sorted { $0.createdAt > $1.createdAt }
    }
    static func validate(_ url: URL) -> String? {
        guard url.isFileURL, fm.fileExists(atPath: url.path) else { return "El archivo no existe." }
        guard let attributes = try? fm.attributesOfItem(atPath: url.path),
              (attributes[.type] as? FileAttributeType) == .typeRegular else { return "El respaldo no es un archivo regular." }
        guard let size = attributes[.size] as? NSNumber, size.int64Value > 0 else { return "El archivo está vacío." }
        guard size.int64Value < 20_000_000_000 else { return "El archivo supera el límite de validación de 20 GB." }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "No se pudo leer el respaldo." }
        defer { try? handle.close() }
        let prefix = handle.readData(ofLength: 4096)
        guard !prefix.isEmpty else { return "El archivo está vacío." }
        let text = String(decoding: prefix, as: UTF8.self).lowercased()
        if url.pathExtension == "sql" && !(text.contains("create") || text.contains("insert") || text.contains("--")) {
            return "No se reconoce una cabecera SQL habitual. No se importó nada."
        }
        return nil
    }
}

struct ServiceHub: View {
    @ObservedObject var tools: Tools
    @ObservedObject var model: Model
    @State private var inspections: [ServiceInspection] = []
    @State private var backups: [DatabaseBackupRecord] = []
    @State private var selectedProject = ""
    @State private var profile = ProjectDatabaseProfile()
    @State private var notice = ""
    @State private var selectedBackup: DatabaseBackupRecord?
    private let kinds: [ManagedServiceKind] = [.mysql, .postgres, .redis, .caddy, .smtp, .php, .node, .queue, .scheduler, .debugger, .tunnel]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Servicios y bases de datos").font(DS.TypeStyle.section)
                    Text("Supervisión central sobre el motor de procesos existente. No se crean supervisores paralelos.")
                        .font(DS.TypeStyle.meta).foregroundColor(.secondary)
                }
                Spacer()
                Button("Actualizar diagnóstico") { refresh() }
            }
            if !notice.isEmpty { Text(notice).font(DS.TypeStyle.meta).foregroundColor(.secondary).textSelection(.enabled) }
            ForEach(inspections) { item in serviceCard(item) }
            Divider()
            backupPanel
        }.panel()
        .onAppear {
            selectedProject = model.sites.first?.id ?? ""
            if !selectedProject.isEmpty { profile = ProjectDatabaseProfile.load(selectedProject) }
            refresh()
            reloadBackups()
        }
        .onChange(of: selectedProject) { value in
            if !value.isEmpty { profile = ProjectDatabaseProfile.load(value) }
        }
        .onChange(of: model.sites.map { $0.id }) { _ in
            if !model.sites.contains(where: { $0.id == selectedProject }) { selectedProject = model.sites.first?.id ?? "" }
        }
    }

    private func refresh() {
        tools.refresh()
        let serviceKinds = self.kinds
        let processTools = self.tools
        let smtpHealthy = self.model.smtp.isEmpty
        DispatchQueue.global(qos: .utility).async {
            let found = serviceKinds.map { ServiceInspector.inspect($0, tools: processTools, smtpHealthy: smtpHealthy) }
            DispatchQueue.main.async { self.inspections = found }
        }
    }
    private func reloadBackups() { backups = DatabaseBackupCatalog.records() }

    @ViewBuilder private func serviceCard(_ item: ServiceInspection) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text(item.kind.title).font(DS.TypeStyle.section)
                Spacer()
                Text(item.processState).font(DS.TypeStyle.meta).foregroundColor(item.processState == "healthy" ? .green : .secondary)
            }
            Text(item.version).font(DS.TypeStyle.meta)
            Text("Arquitectura: " + item.architecture).font(DS.TypeStyle.meta).foregroundColor(.secondary).lineLimit(2)
            Text("Instalación: " + item.installation + (item.executable.isEmpty ? "" : " · " + item.executable))
                .font(DS.TypeStyle.meta).foregroundColor(.secondary).textSelection(.enabled)
            if let port = item.kind.port { Text("127.0.0.1:\(port)").font(.system(size: 11, design: .monospaced)) }
            if let path = item.dataPath { Text("Datos: " + path).font(DS.TypeStyle.meta).foregroundColor(.secondary).textSelection(.enabled) }
            if let uptime = item.uptime { Text("Activo: \(Int(uptime)) s").font(DS.TypeStyle.meta).foregroundColor(.secondary) }
            if let error = item.lastError { Text("Último error: " + error).font(DS.TypeStyle.meta).foregroundColor(.orange) }
            HStack {
                if let key = item.kind.processKeys.first {
                    Button("Iniciar") { start(item.kind, key); refresh() }.disabled(tools.active(key) || item.executable.isEmpty)
                    Button("Detener") { tools.stop(key); refresh() }.disabled(!tools.active(key))
                    Button("Reiniciar") { tools.restart(key); refresh() }.disabled(!tools.active(key))
                    Button("Registros") { tools.selectedLog = key }.disabled(!fm.fileExists(atPath: tools.log(key).path))
                } else if item.kind == .smtp {
                    Button("Registros") { tools.selectedLog = "smtp" }
                } else {
                    Text("El ciclo de vida se controla desde la tarjeta del proyecto.").font(DS.TypeStyle.meta).foregroundColor(.secondary)
                }
                Spacer()
                Button("Diagnosticar") { refresh() }
            }
        }.padding(DS.Space.m).background(DS.inset).cornerRadius(DS.Radius.s)
    }

    private func start(_ kind: ManagedServiceKind, _ key: String) {
        guard ServiceInspector.find(kind.executableNames) != nil else {
            notice = kind.title + " no está instalado o no se detectó en las rutas admitidas."
            return
        }
        if kind == .caddy {
            guard !model.sites.isEmpty else { notice = "Agrega un proyecto antes de iniciar Caddy."; return }
            tools.proxy(model.sites)
            return
        }
        let script = resources.appendingPathComponent("service.sh").path
        guard fm.fileExists(atPath: script) else {
            notice = "No se encontró el controlador de servicios incluido. No se inició un proceso alternativo."
            return
        }
        tools.script(key, "service.sh", [key])
    }

    private var backupPanel: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("Catálogo de respaldos SQL").font(DS.TypeStyle.section)
            Text("Se muestran únicamente respaldos con metadatos verificables. Esta vista no copia directorios de datos activos ni presenta una copia de archivos como respaldo consistente.")
                .font(DS.TypeStyle.meta).foregroundColor(.secondary)
            if model.sites.isEmpty {
                Text("Agrega un proyecto para asociar respaldos.").foregroundColor(.secondary)
            } else {
                Picker("Proyecto", selection: $selectedProject) {
                    ForEach(model.sites) { Text($0.name).tag($0.id) }
                }.frame(maxWidth: 320)
                Group {
                    Picker("Motor", selection: $profile.engine) {
                        ForEach(ProjectDatabaseEngine.allCases) { Text($0.label).tag($0) }
                    }.frame(maxWidth: 320)
                    TextField("Base de datos", text: $profile.database)
                    TextField("Usuario", text: $profile.username)
                    TextField("Host", text: $profile.host)
                    TextField("Puerto", text: $profile.port)
                }
                .onChange(of: profile.engine) { value in profile.port = value.defaultPort }
                HStack {
                    Button("Guardar asociación") {
                        do {
                            guard !selectedProject.isEmpty,
                                  profile.host.range(of: "^[A-Za-z0-9.:-]+$", options: .regularExpression) != nil,
                                  Int(profile.port).map({ $0 > 0 && $0 < 65536 }) == true,
                                  profile.database.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil || profile.database.isEmpty,
                                  profile.username.range(of: "^[A-Za-z0-9_]+$", options: .regularExpression) != nil || profile.username.isEmpty else {
                                notice = "Revisa host, puerto, nombre de base de datos y usuario."
                                return
                            }
                            try profile.save(selectedProject)
                            notice = "Asociación guardada sin modificar el .env ni almacenar contraseñas."
                        } catch { notice = error.localizedDescription }
                    }
                    Text("Solo metadatos de conexión; las credenciales no se guardan aquí.")
                        .font(DS.TypeStyle.meta).foregroundColor(.secondary)
                }
            }
            if backups.isEmpty {
                Text("Todavía no hay respaldos SQL registrados.").foregroundColor(.secondary)
            } else {
                ForEach(backups) { record in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.filename).lineLimit(1)
                            Text("\(record.engine) · \(record.project) · \(ByteCountFormatter.string(fromByteCount: record.byteCount, countStyle: .file))")
                                .font(DS.TypeStyle.meta).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("Mostrar") { NSWorkspace.shared.activateFileViewerSelecting([record.url]) }
                        Button("Eliminar") { removeBackup(record) }
                    }
                }
            }
            HStack {
                Button("Crear respaldo") {
                    guard !selectedProject.isEmpty, !profile.database.isEmpty else {
                        notice = "Selecciona un proyecto y escribe el nombre de su base de datos."
                        return
                    }
                    guard profile.engine != .redis else {
                        notice = "Redis no se exporta como SQL desde esta acción."
                        return
                    }
                    let key = profile.engine == .mysql ? "mysql" : "postgres"
                    guard tools.health(key) else {
                        notice = "El servicio no está saludable. Inícialo y comprueba la conexión antes del respaldo."
                        return
                    }
                    guard !tools.active("db-backup") else { notice = "Ya hay un respaldo en curso."; return }
                    tools.script("db-backup", "database.sh", ["backup", profile.engine.rawValue, profile.database, selectedProject])
                    notice = "Respaldo iniciado. Consulta Registros; al terminar, actualiza el catálogo."
                }.disabled(tools.active("db-backup") || model.sites.isEmpty)
                Button("Actualizar lista") { reloadBackups() }
                Button("Validar respaldo SQL…") { validateExternalBackup() }
                Button("Registro") { tools.selectedLog = "db-backup" }
                Button("Abrir carpeta") {
                    try? fm.createDirectory(at: DatabaseBackupRecord.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    NSWorkspace.shared.open(DatabaseBackupRecord.folder)
                }
            }
        }
    }

    private func validateExternalBackup() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [UTType(filenameExtension: "sql") ?? .data, UTType(filenameExtension: "dump") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let error = DatabaseBackupCatalog.validate(url) { notice = error; return }
        notice = "Archivo legible y con estructura SQL básica. Esto no garantiza que el motor pueda restaurarlo; no se ejecutó ninguna importación."
    }
    private func removeBackup(_ record: DatabaseBackupRecord) {
        guard confirm("Eliminar respaldo SQL", "Se eliminará \(record.filename). Esta acción no se puede deshacer.") else { return }
        do {
            try fm.removeItem(at: record.url)
            try? fm.removeItem(at: record.url.appendingPathExtension("json"))
            reloadBackups()
            notice = "Respaldo eliminado."
        } catch { notice = error.localizedDescription }
    }
}
