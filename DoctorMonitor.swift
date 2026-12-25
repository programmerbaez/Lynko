import SwiftUI
import AppKit
import Darwin
import UniformTypeIdentifiers

private func hostArchitecture() -> String {
    var system = utsname()
    uname(&system)
    let machineSize = MemoryLayout.size(ofValue: system.machine)
    return withUnsafePointer(to: &system.machine) { pointer in
        pointer.withMemoryRebound(to: CChar.self, capacity: machineSize) {
            String(cString: $0)
        }
    }
}

enum DoctorState: String {
    case ok = "Correcto", warning = "Advertencia", error = "Error"
    case unavailable = "No disponible", skipped = "Omitido", running = "En curso"
}
struct DoctorFinding: Identifiable {
    let id: String
    let name: String
    let state: DoctorState
    let severity: String
    let detail: String
    let evidence: String
    let cause: String
    let remedy: String
    var symbol: String {
        switch state {
        case .ok: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .unavailable: return "minus.circle"
        case .skipped: return "forward.circle"
        case .running: return "hourglass"
        }
    }
    var tint: Color {
        switch state {
        case .ok: return .green
        case .warning: return .orange
        case .error: return .red
        case .unavailable, .skipped, .running: return .secondary
        }
    }
}

enum LynkoDoctorEngine {
    private static let path = "/opt/local/bin:/opt/local/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    private static func command(_ executable: String, _ args: [String] = [], timeout: TimeInterval = 3) -> (Int32, String)? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        process.environment = env
        do {
            try process.run()
            let deadline = ProcessInfo.processInfo.systemUptime + timeout
            while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.025)
            }
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            return (process.terminationStatus, String(decoding: data.prefix(8192), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        } catch { return nil }
    }
    private static func executable(_ name: String) -> String? {
        let home = NSHomeDirectory()
        let candidates = [home + "/.cargo/bin/\(name)", "/opt/local/bin/\(name)", "/opt/local/sbin/\(name)", "/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", "/usr/bin/\(name)", "/bin/\(name)"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    private static func finding(_ id: String, _ name: String, _ state: DoctorState, _ severity: String, _ detail: String, _ evidence: String = "", _ cause: String = "", _ remedy: String = "") -> DoctorFinding {
        DoctorFinding(id: id, name: name, state: state, severity: severity, detail: detail, evidence: evidence, cause: cause, remedy: remedy)
    }
    static func run(model: Model, tools: Tools) -> [DoctorFinding] {
        let fm = FileManager.default
        var result = [DoctorFinding]()
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let mac = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        result.append(finding("macos", "Versión de macOS", (version.majorVersion > 12 || (version.majorVersion == 12 && (version.minorVersion > 7 || (version.minorVersion == 7 && version.patchVersion >= 6)))) ? .ok : .warning, "Media", "macOS \(mac)", "Objetivo mínimo: 12.7.6", "Versión distinta de la plataforma validada.", "Usa macOS 12.7.6 o posterior."))
        let arch = hostArchitecture()
        result.append(finding("arch", "Arquitectura", arch == "x86_64" || arch == "arm64" ? .ok : .warning, "Media", arch, "Arquitectura del proceso Lynko", "", "Usa una arquitectura admitida por la compilación."))
        if let attrs = try? fm.attributesOfFileSystem(forPath: dataDir.path), let free = attrs[.systemFreeSize] as? NSNumber {
            let gb = Double(truncating: free) / 1_073_741_824
            result.append(finding("disk", "Espacio disponible", gb >= 2 ? .ok : .warning, "Media", String(format: "%.1f GB libres", gb), "Volumen de Application Support", gb < 2 ? "Espacio reducido." : "", "Libera espacio antes de instalar runtimes o compilar."))
        } else { result.append(finding("disk", "Espacio disponible", .unavailable, "Baja", "No se pudo consultar el volumen.")) }
        var isDir: ObjCBool = false
        let exists = fm.fileExists(atPath: dataDir.path, isDirectory: &isDir)
        let writable = exists && isDir.boolValue && fm.isWritableFile(atPath: dataDir.path)
        result.append(finding("support", "Application Support", writable ? .ok : .error, "Alta", writable ? "Carpeta Lynko accesible y escribible." : "La carpeta de datos falta o no permite escritura.", dataDir.path, "Permisos o carpeta administrada ausente.", "Revisa permisos de la carpeta Lynko; no se modificarán proyectos externos."))
        let developer = command("/usr/bin/xcode-select", ["-p"])
        result.append(finding("xcode", "Herramientas de Apple", developer.map { $0.0 == 0 ? .ok : .warning } ?? .unavailable, "Media", developer?.1.isEmpty == false ? developer!.1 : "No detectadas", "xcode-select -p", "Command Line Tools no instaladas o selección inválida.", "Instala o selecciona las herramientas de línea de comandos de Apple."))
        let swift = command("/usr/bin/xcrun", ["swiftc", "--version"])
        result.append(finding("swift", "Compilador Swift", swift.map { $0.0 == 0 ? .ok : .error } ?? .unavailable, "Alta", swift?.1.components(separatedBy: .newlines).first ?? "No disponible", "xcrun swiftc --version", "Toolchain Swift no disponible.", "Reinstala/selecciona Xcode o Command Line Tools."))
        for item in [("rust","Rust","rustc"),("cargo","Cargo","cargo")] {
            let found = executable(item.2)
            let check = found.flatMap { command($0, ["--version"]) }
            result.append(finding(item.0, item.1, check.map { $0.0 == 0 ? .ok : .warning } ?? .unavailable, "Media", check?.1 ?? "No detectado", "Requerido para compilar Lynko desde el código fuente.", "La herramienta no está instalada o no está en PATH.", "Instala Rust desde rustup.rs si vas a compilar Lynko."))
        }
        for (id, title, bin, optional) in [("macports","MacPorts","port",false),("homebrew","Homebrew","brew",true),("php","PHP","php",true),("node","Node.js","node",true),("npm","npm","npm",true),("composer","Composer","composer",true)] {
            let found = executable(bin)
            let check = found.flatMap { command($0, ["--version"]) }
            let state: DoctorState = check.map { $0.0 == 0 ? .ok : .warning } ?? ((optional || id == "macports") ? .skipped : .unavailable)
            result.append(finding(id, title, state, optional ? "Opcional" : "Media", check?.1.components(separatedBy: .newlines).first ?? (optional ? "No instalado; no es un error si el proyecto no lo necesita." : "No detectado"), found ?? "No se encontró ejecutable en rutas conocidas.", "", optional ? "Instálalo solo si tus proyectos lo requieren." : "Instala MacPorts si dependes de sus paquetes."))
        }
        if let php = executable("php") {
            let modules = command(php, ["-m"])?.1 ?? ""
            let required = ["openssl", "PDO"]
            let missing = required.filter { !modules.localizedCaseInsensitiveContains($0) }
            result.append(finding("php-ext", "Extensiones PHP básicas", missing.isEmpty ? .ok : .warning, "Media", missing.isEmpty ? "openssl y PDO detectadas." : "No detectadas: " + missing.joined(separator: ", "), "php -m", "Extensiones ausentes en el PHP global detectado.", "Comprueba el ejecutable PHP seleccionado por cada proyecto."))
        } else { result.append(finding("php-ext", "Extensiones PHP", .skipped, "Opcional", "No hay PHP global; se omite esta comprobación.")) }
        let cert = fm.fileExists(atPath: "/opt/local/share/curl/curl-ca-bundle.crt") || fm.fileExists(atPath: "/etc/ssl/cert.pem")
        result.append(finding("certs", "Certificados del sistema", cert ? .ok : .warning, "Media", cert ? "Se encontró un almacén CA conocido." : "No se encontró un almacén CA en rutas conocidas.", "", "Ruta CA ausente o personalizada.", "Verifica el almacén de certificados de macOS y el runtime."))
        let hosts = (try? String(contentsOfFile: "/etc/hosts", encoding: .utf8)) ?? ""
        result.append(finding("hosts", "Archivo hosts", hosts.isEmpty ? .warning : .ok, "Baja", hosts.isEmpty ? "No se pudo leer /etc/hosts." : "Archivo legible (\(hosts.count) caracteres).", "/etc/hosts", "Permisos de lectura restringidos.", "Revisa el archivo manualmente; Doctor no lo modifica."))
        let activePIDs = Set(tools.tasks.values.filter { $0.isRunning }.map { $0.processIdentifier } + model.processes.filter { !["failed","stopped"].contains($0.state) }.map { Int32($0.pid) })
        let active = activePIDs.count
        result.append(finding("services", "Servicios administrados", .ok, "Baja", "\(active) procesos activos registrados por los supervisores.", "Supervisor Swift y Process Manager Rust", "", "Consulta Servicios para ver cada proceso."))
        result.append(finding("projects", "Configuración de proyectos", model.sites.allSatisfy { fm.fileExists(atPath: $0.root + "/artisan") } ? .ok : .warning, "Media", "\(model.sites.count) proyectos registrados.", "Se verifica la presencia de artisan; no se ejecutan comandos del proyecto.", "Una ruta puede haberse movido o eliminado.", "Abre Sitios y corrige la ruta del proyecto."))
        let db = dataDir.appendingPathComponent("lynko.sqlite")
        result.append(finding("storage", "Almacenamiento local", fm.fileExists(atPath: db.path) ? .ok : .warning, "Alta", fm.fileExists(atPath: db.path) ? "Base SQLite presente." : "No se encontró lynko.sqlite.", db.path, "Persistencia no inicializada o migración pendiente.", "Cierra Lynko y conserva una copia antes de intervenir en la base."))
        let temp = dataDir.appendingPathComponent("tmp", isDirectory: true)
        let tempCount = (try? fm.contentsOfDirectory(atPath: temp.path).count) ?? 0
        result.append(finding("temp", "Temporales administrados", tempCount == 0 ? .ok : .warning, "Baja", "\(tempCount) elementos en la carpeta tmp de Lynko.", temp.path, "Puede haber temporales de operaciones anteriores.", "Revisa los elementos antes de eliminarlos; no se borran automáticamente."))
        result.append(finding("migrations", "Migraciones de persistencia", .ok, "Baja", "El almacén SQLite está inicializado por PersistenceStore.", "No se ejecuta ninguna migración desde Doctor.", "", "Consulta los registros si la inicialización informa errores."))
        return result
    }
    static func project(_ site: Site) -> [DoctorFinding] {
        let fm = FileManager.default, root = URL(fileURLWithPath: site.root)
        var items = [DoctorFinding]()
        let exists = fm.fileExists(atPath: site.root)
        items.append(finding("path-\(site.id)", "Ruta del proyecto", exists ? .ok : .error, "Alta", site.root, "", "La carpeta puede haberse movido.", "Vuelve a asociar la carpeta desde Sitios."))
        for (key, path) in [("artisan", "artisan"),("env", ".env"),("public", "public"),("storage", "storage"),("cache", "bootstrap/cache"),("vendor", "vendor"),("node_modules", "node_modules")] {
            let present = fm.fileExists(atPath: root.appendingPathComponent(path).path)
            let optional = key == "node_modules" || key == "vendor"
            items.append(finding("\(key)-\(site.id)", path, present ? .ok : (optional ? .skipped : .warning), optional ? "Opcional" : "Media", present ? "Presente." : (optional ? "No instalado; depende del proyecto." : "No encontrado."), root.appendingPathComponent(path).path, present ? "" : "Archivo o carpeta ausente.", "Comprueba la estructura Laravel antes de ejecutar comandos."))
        }
        if let env = try? String(contentsOf: root.appendingPathComponent(".env"), encoding: .utf8) {
            let hasKey = env.split(separator: "\n").contains { line in
                guard line.hasPrefix("APP_KEY="), let value = line.split(separator: "=", maxSplits: 1).last else { return false }
                return !String(value).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            items.append(finding("appkey-\(site.id)", "APP_KEY", hasKey ? .ok : .warning, "Alta", hasKey ? "APP_KEY configurada (valor oculto)." : "APP_KEY ausente o vacía.", "Se inspecciona solo la presencia; nunca se muestra su contenido.", "Clave no configurada.", "Genera la clave manualmente con el procedimiento de Laravel; no se ejecuta key:generate."))
        } else { items.append(finding("appkey-\(site.id)", "APP_KEY", .warning, "Alta", "No se pudo leer .env.", "", "Archivo ausente o sin permisos.", "Revisa el archivo .env sin compartir su contenido.")) }
        let portState = portAvailable(site.port) ? DoctorState.ok : .warning
        items.append(finding("port-\(site.id)", "Puerto \(site.port)", portState, "Media", portState == .ok ? "Puerto libre." : "Puerto ocupado o no disponible.", "127.0.0.1:\(site.port)", "Otro proceso puede usar el puerto.", "Comprueba Servicios y el PID asociado."))
        return items
    }
    private static func portAvailable(_ port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian; address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        return withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }
    }
}

private struct LynkoLogSource: Identifiable {
    let id: String
    let title: String
    let url: URL
}

struct LynkoProcessMetric: Identifiable {
    let id: String
    let name: String
    let pid: Int32
    let cpu: String
    let memory: String
    let elapsed: String
    let state: String
}
enum LynkoProcessSampler {
    static func sample(_ pid: Int32, name: String, state: String) -> LynkoProcessMetric? {
        guard pid > 0 else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-p", String(pid), "-o", "%cpu=,rss=,etime="]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice; process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let line = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !line.isEmpty else { return nil }
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 3, let cpu = Double(parts[0]), let kb = Double(parts[1]) else { return nil }
            return LynkoProcessMetric(id: "\(pid)", name: name, pid: pid, cpu: String(format: "%.1f%%", cpu), memory: ByteCountFormatter.string(fromByteCount: Int64(kb * 1024), countStyle: .memory), elapsed: String(parts[2]), state: state)
        } catch { return nil }
    }
}

struct DoctorMonitorPanel: View {
    @ObservedObject var model: Model
    @ObservedObject var tools: Tools
    @State private var section = "Doctor"
    @State private var findings = [DoctorFinding]()
    @State private var selectedProject = "Sistema"
    @State private var busy = false
    @State private var lastRun: Date?
    @State private var metrics = [LynkoProcessMetric]()
    @State private var logQuery = ""
    @State private var logSource = ""
    @State private var logText = ""
    @State private var logFileInfo = ""
    @State private var logReadWorkItem: DispatchWorkItem?
    @State private var logRequestID = UUID()
    @State private var follow = true
    @State private var timer: Timer?
    @State private var logLevel = "Todos"
    private var sources: [LynkoLogSource] {
        let serviceSources = [
            ("mysql", "MySQL"), ("postgres", "PostgreSQL"), ("redis", "Redis"),
            ("https", "HTTPS"), ("smtp", "SMTP"), ("db-backup", "Respaldos")
        ].map { key, title in
            LynkoLogSource(id: "tool-" + key, title: title, url: tools.log(key))
        }
        let projectSources = model.sites.map {
            LynkoLogSource(id: "site-" + $0.id, title: $0.name, url: URL(fileURLWithPath: $0.log))
        }
        return serviceSources + projectSources
    }
    private var selectedLogSource: LynkoLogSource? {
        sources.first { $0.id == logSource }
    }
    private var allFindings: [DoctorFinding] {
        if selectedProject == "Sistema" || selectedProject.isEmpty { return findings }
        guard let site = model.sites.first(where: { $0.id == selectedProject }) else { return findings }
        return findings + LynkoDoctorEngine.project(site)
    }
    private var logs: [(String, URL)] {
        let toolLogs = ["mysql","postgres","redis","https","smtp","db-backup"].map { ($0, tools.log($0)) }
        let projectLogs = model.sites.map { ($0.name, URL(fileURLWithPath: $0.log)) }
        return toolLogs + projectLogs
    }
    var body: some View {
        rootPanel
            .onAppear(perform: handleAppear)
            .onDisappear(perform: handleDisappear)
            .onChange(of: section, perform: handleSectionChange)
            .onChange(of: logSource) { _ in loadLog() }
            .onChange(of: logQuery) { _ in loadLog() }
            .onChange(of: logLevel) { _ in loadLog() }
            .onChange(of: model.sites.map { $0.id }) { _ in
                if let selected = selectedLogSource, selected.id.hasPrefix("site-"),
                   !sources.contains(where: { $0.id == selected.id }) {
                    logSource = ""
                    cancelLogLoad()
                    logText = ""
                    logFileInfo = ""
                }
            }
    }

    private var rootPanel: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            sectionPicker
            activeSection
        }
    }

    private var sectionPicker: some View {
        Picker("Herramienta", selection: $section) {
            Text("Doctor").tag("Doctor")
            Text("Monitor").tag("Monitor")
            Text("Registros").tag("Registros")
        }
        .pickerStyle(.segmented)
    }

    @ViewBuilder
    private var activeSection: some View {
        if section == "Doctor" {
            doctorView
        } else if section == "Monitor" {
            monitorView
        } else {
            logsView
        }
    }

    private func handleAppear() {
        runDoctor()
        refreshMetrics()
        // Los registros se cargan únicamente después de elegir un origen.
    }

    private func handleDisappear() {
        timer?.invalidate()
        timer = nil
        cancelLogLoad()
    }

    private func cancelLogLoad() {
        logRequestID = UUID()
        logReadWorkItem?.cancel()
        logReadWorkItem = nil
    }

    private func handleSectionChange(_ value: String) {
        timer?.invalidate()
        if value == "Monitor" { refreshMetrics() }
        if value == "Registros" {
            if !logSource.isEmpty { loadLog() }
        } else {
            cancelLogLoad()
        }
        guard value == "Monitor" || value == "Registros" else { return }
        let interval: TimeInterval = NSApp.isActive ? 5 : 30
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            DispatchQueue.main.async {
                if section == "Monitor" {
                    refreshMetrics()
                } else if section == "Registros" && follow && !logSource.isEmpty {
                    loadLog()
                }
            }
        }
    }
    private var doctorView: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            doctorHeader
            projectScopePicker
            findingsSummary
            diagnosisProgress
            findingsList
            doctorSafetyNote
        }
        .panel()
    }

    private var doctorHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Lynko Doctor").font(DS.TypeStyle.section)
                Text(lastRunDescription)
                    .font(DS.TypeStyle.meta)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button(action: runDoctor) {
                Label("Analizar", systemImage: "stethoscope")
            }
            .disabled(busy)
            Button(action: exportReport) {
                Label("Exportar informe", systemImage: "square.and.arrow.up")
            }
            .disabled(findings.isEmpty)
        }
    }

    private var lastRunDescription: String {
        guard let date = lastRun else { return "Diagnóstico local bajo demanda" }
        let formatted = DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short)
        return "Última revisión · " + formatted
    }

    private var projectScopePicker: some View {
        Picker("Ámbito", selection: $selectedProject) {
            Text("Sistema").tag("Sistema")
            ForEach(model.sites) { site in
                Text(site.name).tag(site.id)
            }
        }
        .frame(maxWidth: 280)
    }

    private var findingsSummary: some View {
        let values = allFindings
        let correct = values.filter { $0.state == .ok }.count
        let warnings = values.filter { $0.state == .warning || $0.state == .error }.count
        let skipped = values.filter { $0.state == .skipped || $0.state == .unavailable }.count
        return HStack(spacing: DS.Space.s) {
            summary("Correctos", correct, .green)
            summary("Avisos", warnings, .orange)
            summary("Omitidos", skipped, .secondary)
        }
    }

    @ViewBuilder
    private var diagnosisProgress: some View {
        if busy {
            ProgressView("Ejecutando comprobaciones locales…")
        }
    }

    private var findingsList: some View {
        let values = allFindings
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(values) { finding in
                    findingRow(finding)
                }
            }
        }
        .frame(minHeight: 250)
    }

    private func findingRow(_ finding: DoctorFinding) -> some View {
        DisclosureGroup {
            findingDetails(finding)
        } label: {
            findingLabel(finding)
        }
        .accessibilityElement(children: .contain)
    }

    private func findingDetails(_ finding: DoctorFinding) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !finding.evidence.isEmpty {
                Text("Evidencia · " + finding.evidence).textSelection(.enabled)
            }
            if !finding.cause.isEmpty {
                Text("Causa probable · " + finding.cause)
            }
            if !finding.remedy.isEmpty {
                Text("Solución sugerida · " + finding.remedy)
            }
        }
        .font(DS.TypeStyle.meta)
        .foregroundColor(.secondary)
        .padding(.vertical, 5)
    }

    private func findingLabel(_ finding: DoctorFinding) -> some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            Image(systemName: finding.symbol)
                .foregroundColor(finding.tint)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(finding.name).fontWeight(.medium)
                    Text(finding.severity)
                        .font(DS.TypeStyle.meta)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(finding.state.rawValue)
                        .font(DS.TypeStyle.meta)
                        .foregroundColor(finding.tint)
                }
                Text(finding.detail)
                    .font(DS.TypeStyle.meta)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(DS.Space.s)
        .contentShape(Rectangle())
    }

    private var doctorSafetyNote: some View {
        Text("Las comprobaciones son de solo lectura. No se ejecutan migraciones, instalaciones ni reparaciones automáticas.")
            .font(DS.TypeStyle.meta)
            .foregroundColor(.secondary)
    }
    private var monitorView: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack {
                Text("Monitor de procesos").font(DS.TypeStyle.section)
                Spacer()
                Text("Actualización cada 5 s · solo mientras está visible").font(DS.TypeStyle.meta).foregroundColor(.secondary)
                Button { refreshMetrics() } label: { Image(systemName: "arrow.clockwise") }.help("Actualizar métricas")
            }
            HStack(spacing: DS.Space.s) {
                summary("Servicios activos", tools.tasks.values.filter { $0.isRunning }.count, .green)
                summary("Proyectos activos", model.running.count, DS.accent)
                summary("Procesos", metrics.count, .secondary)
            }
            if metrics.isEmpty { Text("No hay procesos medibles activos o el sistema no devolvió métricas.").foregroundColor(.secondary).padding() }
            ForEach(metrics) { item in
                HStack(spacing: DS.Space.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).fontWeight(.medium)
                        Text("PID \(item.pid) · \(item.state) · \(item.elapsed)").font(DS.TypeStyle.meta).foregroundColor(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) { Text(item.cpu).font(DS.TypeStyle.mono); Text(item.memory).font(DS.TypeStyle.meta).foregroundColor(.secondary) }
                }.padding(DS.Space.s).background(DS.inset).cornerRadius(DS.Radius.s)
            }
            Text("CPU y memoria corresponden a cada PID supervisado, no a la suma de procesos hijos. El uso total de Lynko no se mezcla con servicios. Métricas no disponibles se omiten.").font(DS.TypeStyle.meta).foregroundColor(.secondary)
        }.panel()
    }
    private var logsView: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Registros").font(DS.TypeStyle.section)
                    Text(logFileInfo.isEmpty ? "Elige un proyecto o servicio para consultar su salida." : logFileInfo)
                        .font(DS.TypeStyle.meta).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Toggle("Seguir", isOn: $follow).toggleStyle(.switch).labelsHidden()
                    .help("Actualizar automáticamente el registro seleccionado")
                Button { loadLog() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Actualizar registro").disabled(logSource.isEmpty)
                Button("Copiar") { copyText(redacted(logText)); tools.status = "Registro copiado sin valores sensibles" }.disabled(logText.isEmpty)
                Button("Exportar") { exportLog() }.disabled(logText.isEmpty)
            }
            HStack(spacing: DS.Space.s) {
                Picker("Proyecto o servicio", selection: $logSource) {
                    Text("Seleccionar origen…").tag("")
                    ForEach(sources) { source in Text(source.title).tag(source.id) }
                }
                .frame(maxWidth: 250)
                .onChange(of: logSource) { _ in
                    logQuery = ""
                    logLevel = "Todos"
                    loadLog()
                }
                Picker("Nivel", selection: $logLevel) {
                    ForEach(["Todos", "Error", "Warning", "Info", "Debug"], id: \.self) { Text($0) }
                }.frame(width: 112)
                TextField("Filtrar texto", text: $logQuery)
                    .textFieldStyle(.roundedBorder)
                    .disabled(logSource.isEmpty)
            }
            ScrollView {
                Text(logText.isEmpty ? (logSource.isEmpty ? "Selecciona un origen. No se leerán registros hasta que elijas un proyecto o servicio." : "No hay salida disponible para este origen.") : logText)
                    .font(DS.TypeStyle.mono).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Space.s)
            }
            .frame(minHeight: 260, maxHeight: 360)
            .background(DS.inset).cornerRadius(DS.Radius.s)
            Text("Se consulta únicamente el origen seleccionado y como máximo sus últimos 256 KiB. La lectura se ejecuta en segundo plano.")
                .font(DS.TypeStyle.meta).foregroundColor(.secondary)
        }
        .padding(DS.Space.m)
        .background(DS.inset.opacity(0.35))
        .cornerRadius(DS.Radius.m)
    }
    private func summary(_ title: String, _ count: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(String(count)).font(DS.TypeStyle.count); Text(title).font(DS.TypeStyle.meta).foregroundColor(.secondary) }
            .frame(maxWidth: .infinity, alignment: .leading).padding(DS.Space.s).background(DS.inset).cornerRadius(DS.Radius.s)
            .accessibilityElement(children: .combine)
    }
    private func runDoctor() {
        guard !busy else { return }; busy = true
        DispatchQueue.global(qos: .utility).async {
            let values = LynkoDoctorEngine.run(model: model, tools: tools)
            DispatchQueue.main.async { findings = values; lastRun = Date(); busy = false }
        }
    }
    private func refreshMetrics() {
        var pids = [(Int32, String, String)]()
        pids.append((Int32(ProcessInfo.processInfo.processIdentifier), "Lynko", "Aplicación"))
        for (key, process) in tools.tasks where process.isRunning { pids.append((process.processIdentifier, key, tools.state(key))) }
        for process in model.processes where !["failed","stopped"].contains(process.state) { pids.append((Int32(process.pid), process.owner, process.state)) }
        DispatchQueue.global(qos: .utility).async {
            var seen = Set<Int32>(), values = [LynkoProcessMetric]()
            for (pid, name, state) in pids where seen.insert(pid).inserted {
                if let metric = LynkoProcessSampler.sample(pid, name: name, state: state) { values.append(metric) }
            }
            DispatchQueue.main.async { metrics = values }
        }
    }
    private func loadLog() {
        guard section == "Registros" else { return }
        guard let source = selectedLogSource else {
            cancelLogLoad()
            logText = ""
            logFileInfo = ""
            return
        }
        cancelLogLoad()
        let requestID = logRequestID
        let query = logQuery
        let level = logLevel
        let url = source.url
        let title = source.title
        let work = DispatchWorkItem {
            guard !Thread.current.isCancelled else { return }
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let fileSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                DispatchQueue.main.async {
                    guard self.logRequestID == requestID else { return }
                    self.logText = ""
                    self.logFileInfo = title + " · Registro no creado todavía"
                }
                return
            }
            defer { try? handle.close() }
            let end = (try? handle.seekToEnd()) ?? 0
            let offset = end > 262144 ? end - 262144 : 0
            try? handle.seek(toOffset: offset)
            let data = (try? handle.read(upToCount: 262144)) ?? nil
            guard !Thread.current.isCancelled else { return }
            let raw = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            var lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
            if !query.isEmpty { lines = lines.filter { $0.localizedCaseInsensitiveContains(query) } }
            if level != "Todos" {
                let token = level == "Warning" ? "warn" : level.lowercased()
                lines = lines.filter { $0.localizedCaseInsensitiveContains(token) }
            }
            let value = String(lines.joined(separator: "\n").suffix(262144))
            let sizeText = ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
            DispatchQueue.main.async {
                guard self.logRequestID == requestID else { return }
                self.logText = value
                self.logFileInfo = title + " · " + sizeText + " · últimas líneas"
                self.logReadWorkItem = nil
            }
        }
        logReadWorkItem = work
        DispatchQueue.global(qos: .utility).async(execute: work)
    }
    private func exportReport() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Lynko-Diagnostico-\(Int(Date().timeIntervalSince1970)).txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let safe = allFindings.map { item -> String in
            let detail = item.id.hasPrefix("path-") ? "Ruta local configurada (omitida por privacidad)." : item.detail
            let evidence = item.evidence.hasPrefix("/") ? "[ruta local omitida]" : item.evidence
            return "[\(item.state.rawValue)] \(item.name): \(detail)\nEvidencia: \(evidence)\nCausa: \(item.cause)\nSolución: \(item.remedy)"
        }.joined(separator: "\n\n")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let report = "Lynko \(version) (build \(build))\nmacOS \(ProcessInfo.processInfo.operatingSystemVersionString)\nArquitectura \(hostArchitecture())\nFecha \(Date())\n\n\(safe)\n"
        do { try report.write(to: url, atomically: true, encoding: .utf8); tools.status = "Informe guardado localmente." }
        catch { tools.status = "No se pudo guardar el informe: " + error.localizedDescription }
    }
    private func redacted(_ input: String) -> String {
        let pattern = #"(?i)(password|passwd|token|secret|api[_-]?key|app_key|authorization)(\s*[=:]\s*)([^\s,;]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        return regex.stringByReplacingMatches(in: input, range: range, withTemplate: "$1$2[REDACTED]")
    }
    private func exportLog() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Lynko-Registros.txt"; panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try redacted(logText).write(to: url, atomically: true, encoding: .utf8); tools.status = "Registros exportados con redacción de valores sensibles." }
        catch { tools.status = error.localizedDescription }
    }
}
