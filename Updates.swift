import SwiftUI
import AppKit

private let releasesURL = URL(string:"https://github.com/programmerbaez/Faro/releases")!
private let appVersion = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.0.0"
#if arch(arm64)
private let updateArch = "arm64"
#else
private let updateArch = "x86_64"
#endif

struct UpdateRelease:Decodable {
    let state:String
    let message:String
    let notes:String?
    let version:String?
    let link:String?
    let url:String?
    let digest:String?
    let size:Int?
}

private func runUpdater(_ executable:String,_ arguments:[String]) throws -> Data {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath:executable)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        let text = String(decoding:data.suffix(500),as:UTF8.self)
        throw NSError(domain:"Faro",code:Int(process.terminationStatus),userInfo:[NSLocalizedDescriptionKey:text.isEmpty ? "No se pudo verificar la actualización." : text])
    }
    return data
}

final class UpdateCenter:ObservableObject {
    @Published private(set) var release:UpdateRelease?
    @Published private(set) var busy = false
    @Published private(set) var status = "Consulta las versiones estables de GitHub."
    @Published private(set) var staged:URL?
    @Published private(set) var checked = UserDefaults.standard.object(forKey:"checkedAt") as? Date
    private var attempt = Date.distantPast
    func automatic() {
        guard UserDefaults.standard.bool(forKey:"autoUpdates"),
              Date().timeIntervalSince(checked ?? .distantPast) >= 86400,
              Date().timeIntervalSince(attempt) >= 3600 else { return }
        check()
    }
    func check() {
        guard !busy && staged == nil else { return }
        attempt = Date()
        busy = true
        release = nil
        status = "Consultando GitHub Releases…"
        DispatchQueue.global(qos:.utility).async {
            do {
                let script = resources.appendingPathComponent("releases.pl").path
                let data = try runUpdater("/usr/bin/perl",[script,appVersion,updateArch])
                let result = try JSONDecoder().decode(UpdateRelease.self,from:data)
                DispatchQueue.main.async {
                    self.release = result
                    self.status = result.message
                    self.busy = false
                    if result.state != "error" {
                        self.checked = Date()
                        UserDefaults.standard.set(self.checked,forKey:"checkedAt")
                    }
                }
            } catch { self.failed(error) }
        }
    }
    private func failed(_ error:Error) {
        DispatchQueue.main.async {
            self.busy = false
            self.status = error.localizedDescription
        }
    }
    func download() {
        guard !busy, staged == nil, let item = release, item.state == "ready",
              let url = item.url, let version = item.version, let digest = item.digest, let bytes = item.size else { return }
        busy = true
        status = "Descargando y comprobando Faro " + version + "…"
        let folder = local("Updates").appendingPathComponent(UUID().uuidString)
        DispatchQueue.global(qos:.utility).async {
            do {
                try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let script = resources.appendingPathComponent("prepare-update.sh").path
                _ = try runUpdater("/bin/bash",[script,url,version,digest,String(bytes),updateArch,folder.path])
                DispatchQueue.main.async {
                    self.staged = folder
                    self.busy = false
                    self.status = "Descarga verificada. Lista para instalar."
                }
            } catch {
                try? fm.removeItem(at:folder)
                self.failed(error)
            }
        }
    }
    func discard() {
        guard let dir = staged, !busy else { return }
        staged = nil
        status = release?.message ?? ""
        DispatchQueue.global(qos:.utility).async { try? fm.removeItem(at:dir) }
    }
    func install() {
        guard !busy, let folder = staged, let digest = release?.digest else { return }
        let current = Bundle.main.bundleURL
        let next = folder.appendingPathComponent("unpacked/Faro.app")
        guard current.lastPathComponent == "Faro.app", fm.isWritableFile(atPath:current.deletingLastPathComponent().path),
              !current.path.contains("/AppTranslocation/") else {
            status = "No se puede sustituir la app en esta ubicación. Abre la descarga y copia Faro.app manualmente."
            NSWorkspace.shared.activateFileViewerSelecting([next])
            return
        }
        guard confirm("Instalar y reiniciar Faro","Se cerrará la aplicación y se guardará una copia anterior en la misma carpeta. El paquete proviene de programmerbaez/Faro. La firma local no acredita la identidad del autor.") else { return }
        do {
            let helper = folder.appendingPathComponent(UUID().uuidString + ".sh")
            if !fm.fileExists(atPath:helper.path) {
                try fm.copyItem(at:resources.appendingPathComponent("apply-update.sh"),to:helper)
            }
            let log = local("Actualizacion.log")
            try Data().write(to:log,options:.atomic)
            let output = try FileHandle(forWritingTo:log)
            let process = Process()
            process.executableURL = URL(fileURLWithPath:"/bin/bash")
            process.arguments = [helper.path,String(ProcessInfo.processInfo.processIdentifier),current.path,next.path,digest]
            process.currentDirectoryURL = folder
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            try process.run()
            busy = true
            NSApp.terminate(nil)
        } catch { failed(error) }
    }
}

struct UpdatesPanel:View {
    @ObservedObject var center:UpdateCenter
    let activeJobs:Bool
    @AppStorage("autoUpdates") private var auto = false
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Faro " + appVersion + " · " + updateArch).font(.title2.bold())
            Link("programmerbaez/Faro · GitHub Releases",destination:releasesURL)
            Divider()
            Toggle("Buscar actualizaciones una vez al día",isOn:$auto)
                .toggleStyle(.switch).onChange(of:auto) { enabled in if enabled { center.check() } }
            HStack {
                if center.busy { ProgressView().controlSize(.small) }
                Text(center.status).textSelection(.enabled)
            }
            if let date = center.checked {
                Text("Última consulta " + date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundColor(.secondary)
            }
            actions
            if let notes = center.release?.notes, !notes.isEmpty {
                Divider()
                Text("Notas de la versión").font(.headline)
                Text(notes).textSelection(.enabled)
            }
        }
    }
    private var actions:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Button("Buscar ahora") { center.check() }.disabled(center.busy || center.staged != nil)
                if let link = center.release?.link, let url = URL(string:link) { Link("Ver publicación",destination:url) }
                if center.staged == nil && center.release?.state == "ready" {
                    Button("Descargar") { center.download() }.buttonStyle(.borderedProminent).disabled(center.busy)
                }
            }
            if let folder = center.staged {
                HStack {
                    Button("Instalar y reiniciar…") { center.install() }.buttonStyle(.borderedProminent).disabled(activeJobs || center.busy)
                    Button("Mostrar descarga") { NSWorkspace.shared.open(folder.appendingPathComponent("unpacked")) }
                    Button("Descartar") { center.discard() }
                }
                if activeJobs { Text("Detén los sitios, las colas y los servicios antes de instalar.").foregroundColor(.orange) }
            }
        }
    }
}
