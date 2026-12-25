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
    @Published private(set) var startedAt = [String:Date]()
    @Published private(set) var lastExitCodes = [String:Int32]()
    @Published private(set) var lastErrors = [String:String]()
    @Published private(set) var healthStates = [String:String]()
    var stopping = Set<String>()
    private var launchSpecs = [String:(executable:String,arguments:[String],directory:String)]()
    private var longRunning = Set<String>()
    private func isLongRunning(_ key:String,_ arguments:[String]) -> Bool {
        if ["mysql","postgres","redis","https"].contains(key) || key.hasPrefix("tunnel-") { return true }
        return key.hasPrefix("node-") && arguments.contains("dev")
    }
    func log(_ key:String) -> URL { local("tool-" + key + ".log") }
    func active(_ key:String) -> Bool { tasks[key]?.isRunning == true }
    func state(_ key:String) -> String {
        if stopping.contains(key) { return "stopping" }
        guard active(key) else { return lastErrors[key] == nil ? "stopped" : "failed" }
        return healthStates[key] ?? "running"
    }
    private func probe(_ port:UInt16,_ request:String = "") -> String? {
        let fd = Darwin.socket(AF_INET,SOCK_STREAM,0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var timeout = timeval(tv_sec:0,tv_usec:350000)
        _ = withUnsafePointer(to:&timeout) {
            setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,$0,socklen_t(MemoryLayout<timeval>.size))
        }
        _ = withUnsafePointer(to:&timeout) {
            setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,$0,socklen_t(MemoryLayout<timeval>.size))
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr:inet_addr("127.0.0.1"))
        let connected = withUnsafePointer(to:&address) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
                Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }
        if !request.isEmpty {
            let bytes = Array(request.utf8)
            let length = bytes.count
            let sent = bytes.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.send(fd,base,length,0)
            }
            if sent < 0 { return nil }
        }
        var buffer = [UInt8](repeating:0,count:512)
        let capacity = buffer.count
        let count = buffer.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return Darwin.recv(fd,base,capacity,0)
        }
        if count > 0 { return String(decoding:buffer.prefix(count),as:UTF8.self) }
        return ""
    }
    func health(_ key:String,_ process:Process? = nil) -> Bool {
        guard process?.isRunning ?? active(key) else { return false }
        switch key {
        case "mysql": return !(probe(13306) ?? "").isEmpty
        case "postgres": return probe(15432) != nil
        case "redis":
            let password = (try? String(contentsOf:local("redis/password"),encoding:.utf8))?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            let request = password.isEmpty ? "PING\r\n" : "AUTH \(password)\r\nPING\r\n"
            return (probe(16379,request) ?? "").contains("PONG")
        case "https": return probe(18443) != nil
        default: return true
        }
    }
    func refresh() {
        tick += 1
        let snapshot = tasks
        let previous = healthStates
        DispatchQueue.global(qos:.utility).async {
            var values = [String:(Process,String)]()
            for (key,process) in snapshot {
                let state:String
                if !process.isRunning { state = "stopped" }
                else if ["mysql","postgres","redis","https"].contains(key) {
                    if self.health(key,process) { state = "healthy" }
                    else { state = ["healthy","degraded"].contains(previous[key] ?? "") ? "degraded" : "starting" }
                } else { state = "running" }
                values[key] = (process,state)
            }
            DispatchQueue.main.async {
                for (key,value) in values where self.tasks[key] === value.0 {
                    self.healthStates[key] = value.1
                }
            }
        }
    }
    func start(_ key:String,_ exe:String,_ args:[String],_ path:String = dataDir.path) {
        guard !updating else { return }
        if stopping.contains(key) { status = "Espera a que termine " + key; return }
        if let existing = tasks[key], existing.isRunning { status = "Ya está activo " + key; return }
        tasks.removeValue(forKey:key)
        stopping.remove(key)
        lastExitCodes.removeValue(forKey:key)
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
        var output:FileHandle?
        do {
            let file = log(key)
            try Data().write(to:file,options:.atomic)
            let outputHandle = try FileHandle(forWritingTo:file)
            output = outputHandle
            proc.standardOutput = outputHandle
            proc.standardError = outputHandle
            proc.terminationHandler = { [weak self] finished in
                DispatchQueue.main.async {
                    guard let owner = self else { return }
                    guard owner.tasks[key] === finished else { try? outputHandle.close(); return }
                    owner.tasks.removeValue(forKey:key)
                    owner.startedAt.removeValue(forKey:key)
                    owner.healthStates.removeValue(forKey:key)
                    let requested = owner.stopping.remove(key) != nil
                    owner.lastExitCodes[key] = Int32(finished.terminationStatus)
                    if !requested && finished.terminationStatus != 0 {
                        owner.lastErrors[key] = "Terminó con código \(finished.terminationStatus)"
                    } else if requested { owner.lastErrors.removeValue(forKey:key) }
                    owner.status = key + (requested ? " detenido" : " finalizó con código \(finished.terminationStatus)")
                    try? outputHandle.close()
                }
            }
            try proc.run()
            launchSpecs[key] = (exe,args,path)
            if isLongRunning(key,args) { longRunning.insert(key) }
            else { longRunning.remove(key) }
            tasks[key] = proc
            startedAt[key] = Date()
            lastErrors.removeValue(forKey:key)
            healthStates[key] = "starting"
            status = "Proceso iniciado · " + key
            refresh()
        } catch {
            try? output?.close()
            lastErrors[key] = error.localizedDescription
            status = error.localizedDescription
        }
    }
    func stop(_ key:String) {
        guard let process = tasks[key], process.isRunning, !stopping.contains(key) else { return }
        if ["mysql","postgres","redis"].contains(key) {
            let marker = local(key + "/service.pid")
            let owner = (try? String(contentsOf:marker,encoding:.utf8)) ?? ""
            let attributes = try? FileManager.default.attributesOfItem(atPath:marker.path)
            let modified = attributes?[.modificationDate] as? Date
            let started = startedAt[key] ?? .distantFuture
            let settled = modified.map { $0.timeIntervalSince(started) >= -1 && Date().timeIntervalSince($0) >= 1 } ?? false
            guard owner == String(process.processIdentifier), settled else {
                status = "No se detendrá " + key + " hasta confirmar que terminó su inicialización."
                return
            }
        }
        stopping.insert(key)
        healthStates[key] = "stopping"
        let pid = process.processIdentifier
        guard process.isRunning, tasks[key] === process else {
            stopping.remove(key)
            healthStates.removeValue(forKey:key)
            return
        }
        let ownsGroup = getpgid(pid) == pid
        if ownsGroup && process.isRunning && tasks[key] === process && getpgid(pid) == pid {
            _ = Darwin.kill(-pid,SIGTERM)
        } else if process.isRunning && tasks[key] === process {
            process.terminate()
        } else {
            stopping.remove(key)
            healthStates.removeValue(forKey:key)
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+stopGrace(key)) { [weak self,weak process] in
            guard let self, let process, process.isRunning,
                  process.processIdentifier == pid, self.tasks[key] === process else { return }
            if ownsGroup && getpgid(pid) == pid { _ = Darwin.kill(-pid,SIGKILL) }
            else { _ = Darwin.kill(pid,SIGKILL) }
        }
    }
    private func stopGrace(_ key:String) -> TimeInterval {
        if ["mysql","postgres","redis"].contains(key) { return 30 }
        if key == "https" { return 5 }
        return 2
    }
    func restart(_ key:String) {
        guard let spec = launchSpecs[key] else { status = "No hay una orden de reinicio registrada para " + key; return }
        guard active(key) else { start(key,spec.executable,spec.arguments,spec.directory); return }
        guard !stopping.contains(key) else { status = key + " ya se está deteniendo."; return }
        stop(key)
        guard stopping.contains(key) else { return }
        DispatchQueue.main.asyncAfter(deadline:.now()+stopGrace(key)+0.3) {
            guard !self.active(key) else {
                self.status = "El proceso " + key + " no terminó; no se iniciará otra instancia."
                return
            }
            self.start(key,spec.executable,spec.arguments,spec.directory)
        }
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
                    let owner = (try? String(contentsOf:marker,encoding:.utf8)) ?? ""
                    let attributes = try? FileManager.default.attributesOfItem(atPath:marker.path)
                    let modified = attributes?[.modificationDate] as? Date
                    let started = self.startedAt[key] ?? .distantFuture
                    let settled = modified.map { $0.timeIntervalSince(started) >= -1 && Date().timeIntervalSince($0) >= 1 } ?? false
                    guard owner == String(p.processIdentifier), settled else { return true }
                    return false
                }
                return false
            }
            if waiting.isEmpty {
                for (key,p) in self.tasks where p.isRunning {
                    let pid = p.processIdentifier
                    if key.hasPrefix("node-") && getpgid(pid) == pid { self.updateGroups.insert(pid) }
                    if !self.stopping.contains(key) { self.stop(key) }
                }
                model.stopPHP {
                    if let failure = model.processShutdownError {
                        self.updating = false
                        completion("No se pudieron detener los procesos PHP: " + failure)
                        return
                    }
                    self.awaitExit(ProcessInfo.processInfo.systemUptime + 40,progress,completion)
                }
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
        let marker = "# Lynko-" + String(site.port)
        let legacyMarker = "# Faro-" + String(site.port)
        if add {
            guard let content = try? String(contentsOfFile:"/etc/hosts",encoding:.utf8) else { status = "No se pudo leer hosts"; return }
            guard !content.contains(name) else { status = "El dominio ya figura en hosts"; return }
            admin("printf '\n127.0.0.1 \(name) \(marker)\n' >> /etc/hosts","Agregar dominio local")
        } else {
            let literal = name.replacingOccurrences(of:".",with:"[.]")
            admin("/usr/bin/sed -i '' -e '/^127[.]0[.]0[.]1 \(literal) \(marker)$/d' -e '/^127[.]0[.]0[.]1 \(literal) \(legacyMarker)$/d' /etc/hosts","Retirar únicamente la entrada de Lynko")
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
        if action == "stop" { listening = false }
        status = result
    }
    func tunnelURL(_ key:String) -> String {
        let text = tailText(log(key))
        if let r = text.range(of:"https://[a-z0-9-]+[.]trycloudflare[.]com",options:.regularExpression) { return String(text[r]) }
        return ""
    }
}
