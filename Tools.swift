import AppKit
import SwiftUI
import Darwin

let resources = Bundle.main.resourceURL!
let toolPath = "/opt/local/bin:/opt/local/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
func local(_ name:String) -> URL { dataDir.appendingPathComponent(name) }
func tailText(_ file: URL) -> String {
    guard let f = try? FileHandle(forReadingFrom:file) else { return "" }
    defer { try? f.close() }
    let end = f.seekToEndOfFile()
    f.seek(toFileOffset:end > 32000 ? end - 32000 : 0)
    return String(decoding:f.readData(ofLength:32000),as:UTF8.self)
}
func confirm(_ title:String,_ detail:String) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle:"Cancelar")
    alert.addButton(withTitle:"Continuar")
    return alert.runModal() == .alertSecondButtonReturn
}
extension Site {
    var host:String {
        let safe = name.lowercased().replacingOccurrences(of:"[^a-z0-9]+",with:"-",options:.regularExpression)
        let label = String(safe.prefix(45)).trimmingCharacters(in:CharacterSet(charactersIn:"-"))
        return (label.isEmpty ? "sitio" : label) + "-\(port).test"
    }
    var secure:String { "https://\(host):18443" }
    var debugEnabled:Bool { UserDefaults.standard.bool(forKey:"debug." + root) }
    var dumpsEnabled:Bool { UserDefaults.standard.bool(forKey:"dumps." + root) }
    var mode:Int32 { (debugEnabled ? 2 : 0) + (dumpsEnabled ? 4 : 0) }
}
final class Tools: ObservableObject {
    static let shared = Tools()
    @Published var tasks:[String:Process] = [:]
    @Published var status = ""
    @Published var tick = 0
    @Published var selectedLog = ""
    @Published var listening = false
    var stopping = Set<String>()
    func log(_ key:String) -> URL { local("tool-" + key + ".log") }
    func active(_ key:String) -> Bool { tasks[key]?.isRunning == true }
    func refresh() { tick += 1 }
    func start(_ key:String,_ exe:String,_ args:[String],_ path:String = dataDir.path) {
        guard !updating else { return }
        guard tasks[key] == nil else { status = "Ya está activo " + key; return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath:exe)
        proc.arguments = args
        proc.currentDirectoryURL = URL(fileURLWithPath:path)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = toolPath
        env["XDG_DATA_HOME"] = local("tls").path
        env["XDG_CONFIG_HOME"] = local("config").path
        proc.environment = env
        proc.standardInput = FileHandle.nullDevice
        selectedLog = key
        do {
            let file = log(key)
            try Data().write(to:file,options:.atomic)
            let output = try FileHandle(forWritingTo:file)
            proc.standardOutput = output
            proc.standardError = output
            proc.terminationHandler = { [weak self] finished in
                DispatchQueue.main.async {
                    guard let owner = self else { return }
                    owner.tasks.removeValue(forKey:key)
                    let requested = owner.stopping.remove(key) != nil
                    owner.status = key + (requested ? " detenido" : " finalizó con código \(finished.terminationStatus)")
                    try? output.close()
                }
            }
            try proc.run()
            tasks[key] = proc
            status = "Proceso iniciado · " + key
        } catch { status = error.localizedDescription }
    }
    func stop(_ key:String) {
        guard let p = tasks[key], p.isRunning else { return }
        stopping.insert(key)
        let pid = p.processIdentifier
        if key.hasPrefix("node-") && getpgid(pid) == pid { _ = Darwin.kill(-pid,SIGTERM) }
        else { p.terminate() }
    }
    // Only stop processes started by this instance. Never interrupt package
    // installation or database initialization to replace the bundle.
    private var updateGroups = Set<pid_t>()
    var updating = false
    func prepareForUpdate(_ model:Model,progress:@escaping (String)->Void,completion:@escaping (String?)->Void) {
        updating = true
        let deadline = ProcessInfo.processInfo.systemUptime + 60
        func poll() {
            let waiting = self.tasks.keys.filter { key in
                if ["admin","runtime","llavero"].contains(key) { return true }
                if ["mysql","postgres","redis"].contains(key), let p = self.tasks[key] {
                    let marker = local(key + "/service.pid")
                    return (try? String(contentsOf:marker,encoding:.utf8)) != String(p.processIdentifier)
                }
                return false
            }
            if waiting.isEmpty {
                model.stopPHP()
                for (key,p) in self.tasks where p.isRunning {
                    let pid = p.processIdentifier
                    if key.hasPrefix("node-") && getpgid(pid) == pid { self.updateGroups.insert(pid) }
                    if !self.stopping.contains(key) { self.stop(key) }
                }
                self.awaitExit(ProcessInfo.processInfo.systemUptime + 30,progress,completion)
                return
            }
            let names = waiting.sorted().joined(separator:", ")
            if ProcessInfo.processInfo.systemUptime >= deadline {
                self.updating = false
                completion("Siguen en curso " + names + ". Espera a que terminen y reintenta.")
                return
            }
            progress("Esperando que termine la preparación de " + names + "…")
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { poll() }
        }
        poll()
    }
    private func awaitExit(_ deadline:TimeInterval,_ progress:@escaping (String)->Void,_ completion:@escaping (String?)->Void) {
        updateGroups = updateGroups.filter { Darwin.kill(-$0,0) == 0 || errno != ESRCH }
        if tasks.isEmpty && updateGroups.isEmpty { completion(nil); return }
        let names = (Array(tasks.keys) + (updateGroups.isEmpty ? [] : ["Node.js"])).sorted().joined(separator:", ")
        if ProcessInfo.processInfo.systemUptime >= deadline {
            updating = false
            completion("Instalación aplazada. Revisa los procesos que siguen activos (" + names + ") y reintenta.")
            return
        }
        progress("Deteniendo " + names + "…")
        DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { self.awaitExit(deadline,progress,completion) }
    }
    func close() {
        for key in Array(tasks.keys) where key != "admin" { stop(key) }
    }
    func script(_ key:String,_ file:String,_ args:[String],_ path:String = dataDir.path) {
        start(key,"/bin/bash",[resources.appendingPathComponent(file).path] + args,path)
    }
    func admin(_ command:String,_ reason:String) {
        guard confirm(reason,command) else { return }
        let escaped = command.replacingOccurrences(of:"\\",with:"\\\\").replacingOccurrences(of:"\"",with:"\\\"")
        start("admin","/usr/bin/osascript",["-e","do shell script \"" + escaped + "\" with administrator privileges"])
    }
    func install(_ packages:String) {
        guard fm.isExecutableFile(atPath:"/opt/local/bin/port") else {
            status = "Primero instala MacPorts para Monterey."
            NSWorkspace.shared.open(URL(string:"https://www.macports.org/install.php")!)
            return
        }
        guard packages.range(of:"^[a-z0-9 -]+$",options:.regularExpression) != nil else { return }
        admin("/opt/local/bin/port -N install " + packages,"Instalar paquetes con MacPorts")
    }
    func hosts(_ site:Site,_ add:Bool) {
        let name = site.host
        let marker = "# Faro-" + String(site.port)
        if add {
            guard let content = try? String(contentsOfFile:"/etc/hosts",encoding:.utf8) else { status = "No se pudo leer hosts"; return }
            guard !content.contains(name) else { status = "El dominio ya figura en hosts"; return }
            admin("printf '\\n127.0.0.1 \(name) \(marker)\\n' >> /etc/hosts","Agregar dominio local")
        } else {
            let literal = name.replacingOccurrences(of:".",with:"[.]")
            admin("/usr/bin/sed -i '' '/^127[.]0[.]0[.]1 \(literal) \(marker)$/d' /etc/hosts","Retirar únicamente la entrada de Lynko")
        }
    }
    func proxy(_ sites:[Site]) {
        guard !sites.isEmpty else { status = "Agrega sitios primero"; return }
        var config = "{\n admin off\n auto_https disable_redirects\n skip_install_trust\n}\n"
        for s in sites {
            config += "\(s.secure) {\n bind 127.0.0.1\n tls internal\n reverse_proxy 127.0.0.1:\(s.port)\n}\n"
        }
        do {
            let file = local("Caddyfile")
            try config.write(to:file,atomically:true,encoding:.utf8)
            start("https","/usr/bin/env",["caddy","run","--config",file.path,"--adapter","caddyfile"])
        } catch { status = error.localizedDescription }
    }
    func trust() {
        let cert = local("tls/caddy/pki/authorities/local/root.crt")
        guard fm.fileExists(atPath:cert.path) else { status = "Inicia HTTPS primero y revisa su registro"; return }
        guard confirm("Confiar en la autoridad local de Lynko","Se añadirá al llavero de tu usuario. Protege la clave privada en la carpeta tls. Puedes retirar la confianza en Acceso a Llaveros.") else { return }
        start("llavero","/usr/bin/security",["add-trusted-cert","-r","trustRoot","-p","ssl","-k",fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keychains/login.keychain-db").path,cert.path])
    }
    func debugger(_ action:String) {
        guard !updating else { return }
        let result = message(debug_action(action))
        if result.isEmpty && action == "listen" { listening = true }
        status = result
    }
    func tunnelURL(_ key:String) -> String {
        let text = tailText(log(key))
        if let r = text.range(of:"https://[a-z0-9-]+[.]trycloudflare[.]com",options:.regularExpression) { return String(text[r]) }
        return ""
    }
}
