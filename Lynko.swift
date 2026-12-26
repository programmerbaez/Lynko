import SwiftUI
import AppKit
import Darwin

let fm = FileManager.default
let dataDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Lynko")
let inbox = dataDir.appendingPathComponent("Mail")
let settings = dataDir.appendingPathComponent("sites.json")
let mailConfig = """
MAIL_MAILER=smtp
MAIL_HOST=127.0.0.1
MAIL_PORT=1025
MAIL_USERNAME=null
MAIL_PASSWORD=null
MAIL_ENCRYPTION=null
MAIL_SCHEME=smtp
MAIL_FROM_ADDRESS=dev@example.test
"""
func message(_ ptr: UnsafeMutablePointer<CChar>) -> String {
    defer { release_reply(ptr) }
    return String(cString: ptr)
}
func choose(_ folder: Bool) -> String? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = !folder
    panel.canChooseDirectories = folder
    panel.allowsMultipleSelection = false
    return panel.runModal() == .OK ? panel.url?.resolvingSymlinksInPath().path : nil
}
func copyText(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
struct Site: Codable, Identifiable {
    let projectID: String
    let root: String
    let port: UInt16
    var php: String
    var id: String { projectID }
    enum CodingKeys: String, CodingKey { case projectID, root, port, php }
    init(root: String, port: UInt16, php: String, projectID: String = UUID().uuidString.lowercased()) {
        self.projectID = projectID; self.root = root; self.port = port; self.php = php
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        projectID = try values.decodeIfPresent(String.self, forKey: .projectID) ?? UUID().uuidString.lowercased()
        root = try values.decode(String.self, forKey: .root)
        port = try values.decode(UInt16.self, forKey: .port)
        php = try values.decode(String.self, forKey: .php)
    }
    var name: String { URL(fileURLWithPath: root).lastPathComponent }
    var url: String { "http://127.0.0.1:\(port)" }
    var worker: UInt16 { port + 20000 }
    var log: String { dataDir.appendingPathComponent("\(port).log").path }
}
struct ManagedProcess:Decodable,Identifiable {
    let id:String
    let owner:String
    let executable:String
    let pid:UInt32
    let processGroup:UInt32?
    let port:UInt16
    let kind:Int32
    let state:String
    let startedAt:TimeInterval
    let uptime:TimeInterval
    let exitCode:Int32?
    let lastError:String?
    let log:String
    let restartPolicy:String
    let restartAttempts:Int
    enum CodingKeys:String,CodingKey {
        case id,owner,executable,pid,port,kind,state,uptime,log
        case processGroup = "process_group"
        case startedAt = "started_at"
        case exitCode = "exit_code"
        case lastError = "last_error"
        case restartPolicy = "restart_policy"
        case restartAttempts = "restart_attempts"
    }
}
final class Model: ObservableObject {
    @Published var page = 0
    @Published var startupFailures = [String:String]()
    var launchIDs = [UInt16:UUID]()
    var launchGeneration = 0
    @Published var sites = [Site]()
    @Published var starting = Set<UInt16>()
    @Published var phpPaths = [UInt16:String]()
    @Published var phpVersions = [UInt16:String]()
    @Published var running = Set<UInt16>()
    @Published var processes = [ManagedProcess]()
    @Published var processShutdownError:String?
    private var refreshInFlight = false
    @Published var error = ""
    @Published var smtp = ""
    var writable = true
    init() {
        umask(0o077)
        _ = PHPResolver.inherited
        setenv("PATH",toolPath,1)
        smtp = message(mail_start(inbox.path,1025))
        do {
            try PersistenceStore.shared.open()
            var needsIdentityRewrite = false
            if fm.fileExists(atPath: settings.path) {
                let original = try Data(contentsOf: settings)
                sites = try JSONDecoder().decode([Site].self, from: original)
                for index in sites.indices {
                    sites[index].php = LynkoIdentity.migratedRuntimePath(sites[index].php, in: dataDir.deletingLastPathComponent())
                }
                let raw = (try? JSONSerialization.jsonObject(with: original)) as? [[String: Any]]
                needsIdentityRewrite = raw?.contains(where: { $0["projectID"] == nil }) == true
                if needsIdentityRewrite {
                    let archive = dataDir.appendingPathComponent("migration-backup-" + UUID().uuidString)
                    try fm.createDirectory(at: archive, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try fm.copyItem(at: settings, to: archive.appendingPathComponent("sites.json"))
                }
            }
            sites = try PersistenceStore.shared.importLegacySites(sites)
            if needsIdentityRewrite { try JSONEncoder().encode(sites).write(to: settings, options: .atomic) }
            try PersistenceStore.shared.importUserDefaults()
            let keychainFailures = LynkoKeychain.shared.migrateLegacyCredentials(in: dataDir)
            if !keychainFailures.isEmpty { self.error = "No se pudieron copiar algunas credenciales al llavero. Los archivos originales siguen intactos." }
            if fm.fileExists(atPath: settings.path) { try JSONEncoder().encode(sites).write(to: settings, options: .atomic) }
        } catch {
            writable = false
            self.error = "No se pudo inicializar la persistencia segura. Los datos originales se conservaron. " + error.localizedDescription
        }
        refresh()
    }
    func save(_ next: [Site]) {
        guard writable else { error = "Revisa sites.json antes de guardar"; return }
        do {
            try PersistenceStore.shared.open()
            let normalized = try PersistenceStore.shared.importLegacySites(next)
            try JSONEncoder().encode(normalized).write(to: settings, options: .atomic)
            sites = normalized
            let ids = Set(normalized.map { $0.id })
            startupFailures = startupFailures.filter { ids.contains($0.key) }
        }
        catch { self.error = error.localizedDescription }
    }
    func add(_ php: String, folder:String? = nil) {
        guard let path = folder ?? choose(true) else { return }
        guard fm.fileExists(atPath: path + "/artisan") else { error = "Selecciona una carpeta con artisan"; return }
        guard !sites.contains(where: { $0.root == path }) else { error = "El sitio ya está registrado"; return }
        guard let port = (UInt16(8100)...UInt16(9999)).first(where: { p in !sites.contains { $0.port == p } }) else { return }
        let added = Site(root:path,port:port,php:php)
        save(sites + [added])
        if sites.contains(where:{ $0.root == path }) && Startup.enabled && Startup.includes(added) {
            startPHP(added,queue:false)
        }
    }
    func relocate(_ site:Site) {
        guard !running.contains(site.port), !starting.contains(site.port) else {
            error = "Detén el servidor antes de cambiar la ubicación del proyecto."
            return
        }
        guard let selected = choose(true) else { return }
        let path = URL(fileURLWithPath:selected).resolvingSymlinksInPath().standardizedFileURL.path
        guard fm.fileExists(atPath:path + "/artisan"),
              fm.fileExists(atPath:path + "/public/index.php"),
              fm.fileExists(atPath:path + "/vendor/autoload.php") else {
            error = "La carpeta seleccionada no parece una raíz Laravel completa. Se requieren artisan, public/index.php y vendor/autoload.php."
            return
        }
        guard !sites.contains(where:{ $0.id != site.id && URL(fileURLWithPath:$0.root).resolvingSymlinksInPath().standardizedFileURL.path == path }) else {
            error = "La nueva carpeta ya está registrada como otro proyecto."
            return
        }
        guard path != URL(fileURLWithPath:site.root).resolvingSymlinksInPath().standardizedFileURL.path else { return }
        let moved = Site(root:path,port:site.port,php:site.php,projectID:site.projectID)
        save(sites.map { $0.id == site.id ? moved : $0 })
        guard sites.first(where:{$0.id == site.id})?.root == path else { return }
        // Conserva los perfiles y preferencias vinculados a la ruta anterior.
        let defaults = UserDefaults.standard
        let migrations = [
            (ProjectRuntimeProfile.key(site.root),ProjectRuntimeProfile.key(path)),
            (Startup.key(site),Startup.key(moved)),
            ("debug." + site.root,"debug." + path),
            ("dumps." + site.root,"dumps." + path)
        ]
        for (oldKey,newKey) in migrations where oldKey != newKey {
            if let value = defaults.object(forKey:oldKey), defaults.object(forKey:newKey) == nil {
                defaults.set(value,forKey:newKey)
            }
        }
        startupFailures.removeValue(forKey:site.id)
        error = "Ubicación actualizada: " + path
        refresh()
    }
    func addProjects(_ folders:[String],php:String) -> (added:Int,skipped:Int) {
        var added = 0
        var skipped = 0
        for folder in folders {
            let path = URL(fileURLWithPath:folder).resolvingSymlinksInPath().standardizedFileURL.path
            guard fm.fileExists(atPath:path + "/artisan"),
                  !sites.contains(where:{ URL(fileURLWithPath:$0.root).resolvingSymlinksInPath().standardizedFileURL.path == path }) else {
                skipped += 1
                continue
            }
            let previousCount = sites.count
            add(php,folder:path)
            if sites.count > previousCount { added += 1 }
            else { skipped += 1 }
        }
        return (added,skipped)
    }
    func refresh() {
        guard !refreshInFlight else { return }
        refreshInFlight = true
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let raw = message(job_snapshot())
            let records = (try? JSONDecoder().decode([ManagedProcess].self,from:Data(raw.utf8))) ?? []
            let mailHealthy = mail_state(1025)
            DispatchQueue.main.async {
                guard let owner = self else { return }
                owner.refreshInFlight = false
                owner.processes = records
                owner.smtp = mailHealthy ? "" : "SMTP no disponible en 127.0.0.1:1025"
                // Un proceso degradado sigue vivo: no se debe cerrar su túnel ni presentarlo como detenido.
                let active = Set(records.filter { ["healthy", "running", "degraded"].contains($0.state) }.map { $0.port })
                owner.starting.formUnion(records.filter { $0.state == "starting" || $0.state == "stopping" }.map { $0.port })
                for site in owner.sites {
                    if let record = records.first(where: { $0.port == site.port }) {
                        if record.state == "failed" || record.state == "degraded" {
                            let reason = record.lastError ?? (record.state == "degraded" ? "El proceso sigue activo, pero la aplicación no supera la comprobación HTTP." : "El proceso terminó.")
                            owner.startupFailures[site.id] = reason
                            if record.state == "failed" { owner.phpPaths.removeValue(forKey:site.port) }
                        } else if record.state == "healthy" || record.state == "running" {
                            owner.startupFailures.removeValue(forKey:site.id)
                        }
                    }
                    if !active.contains(site.port), owner.running.contains(site.port) {
                        Tools.shared.stop("tunnel-\(site.port)")
                        owner.error = site.name + " dejó de estar disponible. Consulta el registro."
                    }
                }
                owner.running = active
                owner.phpPaths = owner.phpPaths.filter { active.contains($0.key) }
                let phpProcessPorts = Set(records.filter { ["healthy","running","degraded","starting","stopping"].contains($0.state) }.map { $0.port })
                owner.phpVersions = owner.phpVersions.filter { phpProcessPorts.contains($0.key) }
            }
        }
    }
    func stopJob(_ port:UInt16,completion:(()->Void)? = nil) {
        starting.insert(port)
        processLifecycleQueue.async {
            let remains = job_state(port,true)
            DispatchQueue.main.async {
                self.starting.remove(port)
                if remains {
                    self.error = "No se pudo confirmar la detención del proceso en el puerto \(port)."
                } else {
                    self.processes.removeAll { $0.port == port }
                    self.running.remove(port)
                    self.phpPaths.removeValue(forKey:port)
                    self.phpVersions.removeValue(forKey:port)
                }
                self.refresh()
                completion?()
            }
        }
    }
    func toggle(_ site: Site, _ queue: Bool) {
        let p = queue ? site.worker : site.port
        let managed = processes.contains { $0.port == p && !["failed","stopped"].contains($0.state) }
        if managed || running.contains(p) {
            if !queue { Tools.shared.stop("tunnel-\(p)") }
            stopJob(p)
        } else { startPHP(site,queue:queue) }
    }

    func removeSite(_ site:Site) {
        let port = site.port
        let worker = site.worker
        launchIDs.removeValue(forKey:port)
        launchIDs.removeValue(forKey:worker)
        starting.remove(port)
        starting.remove(worker)
        stopJob(port)
        stopJob(worker)
        running.remove(port)
        running.remove(worker)
        phpPaths.removeValue(forKey:port)
        Tools.shared.stop("tunnel-\(port)")
        Tools.shared.stop("node-\(port)")
        if Tools.shared.active("https") { Tools.shared.stop("https") }

        save(sites.filter { $0.id != site.id })
        guard !sites.contains(where:{ $0.id == site.id }) else { return }
        UserDefaults.standard.removeObject(forKey:Startup.key(site))
        UserDefaults.standard.removeObject(forKey:"debug." + site.root)
        UserDefaults.standard.removeObject(forKey:"dumps." + site.root)
        startupFailures.removeValue(forKey:site.id)
        refresh()
    }
}
private struct LynkoLogo: View {
    let size: CGFloat
    private static let icon = NSImage(contentsOf: resources.appendingPathComponent("Lynko.icns"))
    var body: some View {
        Image(nsImage: Self.icon ?? NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct Dashboard: View {
    @ObservedObject var updates:UpdateCenter
    @ObservedObject var model:Model
    @ObservedObject var mailbox:MailStore
    @Binding var page:Int
    @ObservedObject var tools = Tools.shared
    @AppStorage("php") var php = "php"
    let pages = ["General","Sitios","PHP","Servicios","Correo","Registros","Node.js","Dominios","Expose","Dumps","Depurador","Integraciones","Atajos","Acerca de","Actualizaciones","Doctor y Monitor"]
    let icons = ["square.grid.2x2","globe","terminal","server.rack","envelope","doc.text","hexagon","lock.shield","network","tray.full","ladybug","puzzlepiece","keyboard","info.circle","arrow.down.circle","stethoscope"]
    let clock = Timer.publish(every:2,on:.main,in:.common).autoconnect()
    @State private var query = ""
    @State private var railOpen = false
    /// "iconos", "cursor" o "abierta"; se elige en Ajustes.
    @AppStorage("sidebarMode") private var sidebarMode = "cursor"
    @State private var history = [Int]()
    @State private var goingBack = false
    @State private var persistenceNotice = ""
    @State private var securityFindings = [String]()
    @AppStorage("glass") private var glass = true
    @AppStorage("appearance") private var appearance = "sistema"
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @Environment(\.accessibilityReduceMotion) private var still
    @ViewBuilder private var activePage:some View {
        if page == 4 {
            MailPanel(store:mailbox,model:model)
        } else if page == 1 {
            SiteBrowser(model:model,tools:tools,php:php,page:$page,query:$query)
        } else {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:18) {
                    if page == 0 { overview }
                    else if page == 2 || page == 6 { RuntimeWorkbench(kind: page == 2 ? .php : .node, model: model); content }
                    else if page == 2 || page == 6 || page == 3 || page == 5 { content }
                    else { VStack(alignment:.leading,spacing:14) { content }.panel() }
                }.frame(maxWidth:860).padding(DS.Space.xl).frame(maxWidth:.infinity)
            }
        }
    }
    private var changePage:AnyTransition {
        still ? .identity : .opacity.combined(with:.move(edge:.trailing))
    }
    var body:some View {
        ZStack(alignment:.topLeading) {
            VStack(spacing:0) {
                mainPanel
                dock.padding(.top,8)
            }.padding(.leading,sidebarMode == "abierta" ? 212 : 88).padding(.trailing,16).padding(.top,34).padding(.bottom,6)
            navigation.padding(.leading,14).padding(.top,34).padding(.bottom,6)
        }.frame(minWidth:935,minHeight:610)
            .background(AuroraBackdrop(translucent:glass && !reduced))
            .preferredColorScheme(appearance == "claro" ? .light : (appearance == "oscuro" ? .dark : nil))
            .onChange(of:page) { [page] _ in
                if goingBack { goingBack = false } else { history.append(page) }
            }
            .onReceive(clock) { _ in
                if NSApp.isActive && (page == 8 || page == 9 || page == 10) { tools.refresh() } }
            .onChange(of:model.sites.map { $0.id }) { ids in
                mailbox.reload()
                if let newID = ids.last, ids.count > previousCount {
                    query = ""
                    UserDefaults.standard.set(newID,forKey:"lastSite")
                }
                previousCount = ids.count
            }.onAppear { previousCount = model.sites.count }
            .ignoresSafeArea(.container,edges:.top)
            .buttonStyle(LynkoButton())
            .sheet(isPresented:$palette) { CommandPalette(commands:commands,presented:$palette) }
            .overlay(alignment:.bottomTrailing) { notifications }
            .background(shortcutButtons).font(DS.TypeStyle.body).tint(DS.accent)
    }
    @State private var previousCount = 0
    private var mainPanel:some View {
        let shape = RoundedRectangle(cornerRadius:32,style:.continuous)
        return VStack(spacing:0) {
            header
            ZStack {
                activePage.id(page).transition(changePage)
            }.animation(still ? nil : .spring(response:0.45,dampingFraction:0.88),value:page)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .padding(.bottom,10)
        }
        .background(shape.fill(panelFill))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.18)).allowsHitTesting(false))
    }
    private var panelFill:Color {
        if reduced { return Color(nsColor:.windowBackgroundColor) }
        return Color(nsColor:.windowBackgroundColor).opacity(glass ? 0.55 : 0.92)
    }
    private var railExpanded:Bool {
        sidebarMode == "abierta" || (sidebarMode == "cursor" && railOpen)
    }
    private var railFloating:Bool { sidebarMode == "cursor" && railOpen }
    private var navigation:some View {
        let shape = RoundedRectangle(cornerRadius:30,style:.continuous)
        return VStack(spacing:4) {
            LynkoLogo(size:36).padding(.top,10).padding(.bottom,4)
            GeometryReader { geo in
                // Reparte todo el alto entre los 16 iconos; si la ventana es muy baja, se desplaza.
                let slot = min(max((geo.size.height - 30) / 16,34),58)
                ScrollView(.vertical,showsIndicators:false) {
                    VStack(spacing:0) {
                        ForEach([0,1,2,6,7,8,3,4,9,10,5,15,12,11,14,13],id:\.self) { i in
                            if i == 1 || i == 3 || i == 9 { Divider().padding(.horizontal,12).frame(height:8) }
                            RailItem(title:pages[i],icon:icons[i],selected:i == page,badge:badge(i),expanded:railExpanded,height:slot) { page = i }
                        }
                    }.padding(.horizontal,6).frame(minHeight:geo.size.height)
                }
            }.padding(.bottom,4)
        }
        .frame(width:railExpanded ? 184 : 60)
        .background(shape.fill(Color(nsColor:.windowBackgroundColor).opacity(railFloating || reduced ? 0.97 : 0.55)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.22)).allowsHitTesting(false))
        .shadow(color:.black.opacity(railFloating ? 0.28 : 0.10),radius:14,y:5)
        .onHover { value in withAnimation(still ? nil : .spring(response:0.4,dampingFraction:0.8)) { railOpen = value } }
    }
    private func goBack() {
        guard let previous = history.popLast() else { return }
        goingBack = previous != page
        page = previous
    }
    private var greeting:String {
        let hour = Calendar.current.component(.hour,from:Date())
        if hour < 12 { return "Buenos días" }
        return hour < 19 ? "Buenas tardes" : "Buenas noches"
    }
    private var header:some View {
        HStack(spacing:10) {
            if page != 0 {
                Image(systemName:icons[page]).font(.system(size:16,weight:.semibold))
                    .frame(width:40,height:40).background(Circle().fill(Color.primary.opacity(0.10)))
            }
            Text(page == 0 ? greeting : pages[page]).font(.system(size:24,weight:.bold)).lineLimit(1)
            Spacer()
            CircleButton(icon:"chevron.left",help:"Volver",action:goBack)
                .disabled(history.isEmpty).opacity(history.isEmpty ? 0.4 : 1)
            if page == 1 {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundColor(.secondary)
                    TextField("Buscar sitio o carpeta",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).help("Limpiar búsqueda") }
                }.padding(.horizontal,12).frame(width:230,height:36).background(Capsule().fill(Color.primary.opacity(0.08)))
                CircleButton(icon:"plus",help:"Agregar sitio (⌘N)") { model.add(php) }
            } else if page == 4 {
                Text(mailbox.items.count == 1 ? "1 mensaje" : "\(mailbox.items.count) mensajes").foregroundColor(.secondary)
            }
            CircleButton(icon:"magnifyingglass",help:"Paleta de comandos (⌘K)") { palette = true }
            CircleButton(icon:appearance == "oscuro" ? "sun.max.fill" : "moon.fill",help:"Cambiar entre claro y oscuro") {
                appearance = appearance == "oscuro" ? "claro" : "oscuro"
            }
            CircleButton(icon:"gearshape.fill",help:"Ajustes (⌘,)",action:showPreferences)
        }.padding(.horizontal,24).frame(height:72)
    }
    private func dockItem(_ i:Int,_ icon:String,_ colors:[Color]) -> DockButton {
        DockButton(icon:icon,help:pages[i],colors:colors,badge:i == 4 ? unreadCount : 0,active:page == i) { page = i }
    }
    private var dock:some View {
        HStack(spacing:22) {
            dockItem(1,"globe",[Color(red:0.45,green:0.75,blue:0.98),Color(red:0.19,green:0.41,blue:0.90)])
            dockItem(4,"envelope.fill",[Color(red:0.98,green:0.78,blue:0.40),Color(red:0.90,green:0.53,blue:0.22)])
            dockItem(2,"terminal.fill",[Color(red:0.93,green:0.50,blue:0.75),Color(red:0.77,green:0.22,blue:0.53)])
            dockItem(3,"server.rack",[Color(red:0.55,green:0.85,blue:0.62),Color(red:0.28,green:0.63,blue:0.38)])
            dockItem(5,"doc.text.fill",[Color(red:0.69,green:0.61,blue:0.97),Color(red:0.42,green:0.31,blue:0.83)])
            Divider().frame(height:24)
            DockButton(icon:"play.fill",help:"Iniciar todos los sitios",colors:[.green,Color(red:0.10,green:0.50,blue:0.25)]) { model.startSites(automatic:false) }
                .disabled(model.sites.isEmpty).opacity(model.sites.isEmpty ? 0.45 : 1)
            DockButton(icon:"stop.fill",help:"Detener todos los servidores",colors:[Color(red:0.95,green:0.43,blue:0.45),Color(red:0.82,green:0.22,blue:0.27)]) { stopServers(model,tools) }
            dockItem(15,"stethoscope",[Color(white:0.25),Color(white:0.08)])
        }
        .padding(.horizontal,26).padding(.vertical,6)
        .background(.ultraThinMaterial,in:Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25)).allowsHitTesting(false))
    }
    private var notifications:some View {
        VStack(alignment:.trailing,spacing:DS.Space.s) {
            if !model.error.isEmpty { notice(model.error,true) }
            if !tools.status.isEmpty { notice(tools.status,false) }
        }.frame(maxWidth:390).padding(DS.Space.l).padding(.bottom,72)
    }
    private func notice(_ value:String,_ error:Bool) -> some View {
        let info = !error && (value.hasPrefix("Proceso iniciado") || value.hasSuffix(" detenido") ||
            value.hasSuffix("código 0") || value.contains("copiada al portapapeles"))
        return HStack(alignment:.top,spacing:DS.Space.s) {
            Image(systemName:info ? "info.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundColor(info ? DS.accent : (error ? .red : .orange))
            Text(value).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
            Button { if error { model.error = "" } else { tools.status = "" } } label: {
                Image(systemName:"xmark")
            }.buttonStyle(.plain).help("Cerrar aviso")
        }.padding(DS.Space.m).background(Color(nsColor:.controlBackgroundColor))
            .cornerRadius(DS.Radius.m).overlay(RoundedRectangle(cornerRadius:DS.Radius.m).strokeBorder(DS.hairline))
            .shadow(color:.black.opacity(0.12),radius:8,y:3)
            .task(id:value) {
                guard info else { return }
                do { try await Task.sleep(nanoseconds:4_000_000_000) } catch { return }
                if tools.status == value { tools.status = "" }
            }
    }
    private var liveCount:Int { model.sites.filter { model.running.contains($0.port) }.count }
    private var unreadCount:Int { max(0,mailbox.items.count - mailbox.opened.count) }
    private func badge(_ i:Int) -> Int { i == 1 ? liveCount : (i == 4 ? unreadCount : 0) }
    private var quickActions:some View {
        HStack(spacing:DS.Space.s) {
            Button { page = 1; model.add(php) } label: { Label("Agregar sitio",systemImage:"plus") }.buttonStyle(LynkoButton(.primary))
            Button { model.startSites(automatic:false) } label: { Label("Iniciar todos",systemImage:"play.fill") }.disabled(model.sites.isEmpty)
            Button { page = 4 } label: { Label("Abrir correo",systemImage:"envelope") }
            Spacer()
            Button("Detener PHP") { model.stopPHP() }
                .disabled(!model.processes.contains(where:{ !["failed","stopped"].contains($0.state) }) && model.starting.isEmpty)
        }
    }
    private func environmentRow(_ site:Site) -> some View {
        let live = model.running.contains(site.port)
        let process = model.processes.first(where:{ $0.port == site.port })
        let managed = process.map { !["failed","stopped"].contains($0.state) } ?? false
        return HStack(spacing:DS.Space.m) {
            Image(systemName:"folder").foregroundColor(.secondary)
            VStack(alignment:.leading,spacing:2) {
                Text(site.name).lineLimit(1).help(site.root)
                if let process {
                    Text("PID \(process.pid) · \(process.state) · \(Int(process.uptime)) s")
                        .font(DS.TypeStyle.meta).foregroundColor(process.state == "healthy" ? .secondary : .orange)
                }
            }
            Spacer()
            StatusPill(live:live,port:site.port)
            Button { NSWorkspace.shared.open(URL(string:site.url)!) } label: {
                Image(systemName:"arrow.up.right.square")
            }.buttonStyle(LynkoButton(.icon)).help("Abrir " + site.url).disabled(!live)
            Button { model.relocate(site) } label: {
                Image(systemName:"folder")
            }.buttonStyle(LynkoButton(.icon)).help("Cambiar ubicación de " + site.name)
            Button { model.toggle(site,false) } label: {
                Image(systemName:managed ? "stop.fill" : "play.fill")
            }.buttonStyle(LynkoButton(.icon)).help((managed ? "Detener " : "Iniciar ") + site.name).disabled(model.starting.contains(site.port))
        }.padding(DS.Space.s).modifier(HoverRow(selected:false))
    }
    private func heroStat(_ value:Int,_ label:String) -> some View {
        VStack(alignment:.leading,spacing:2) {
            Text(String(value)).font(.system(size:22,weight:.bold)).monospacedDigit()
            Text(label).font(DS.TypeStyle.meta).foregroundColor(.secondary)
        }.padding(.leading,12).overlay(alignment:.leading) { Rectangle().fill(DS.accent).frame(width:2) }
    }
    private var heroCard:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Sitios activos").font(.headline)
            HStack(alignment:.firstTextBaseline,spacing:8) {
                Text(String(liveCount)).font(.system(size:44,weight:.bold)).monospacedDigit()
                Text("de \(model.sites.count) registrados").foregroundColor(.secondary)
            }
            HStack(spacing:28) {
                heroStat(model.running.count,"procesos PHP")
                heroStat(mailbox.items.count,"correos")
                heroStat(unreadCount,"sin leer")
                Spacer()
            }
            quickActions
        }.panel()
    }
    private func meter(_ label:String,_ value:Int,_ total:Int) -> some View {
        let fraction = total > 0 ? min(1,CGFloat(value) / CGFloat(total)) : 0
        return VStack(spacing:4) {
            HStack { Text(label).fontWeight(.semibold); Spacer(); Text("\(value) de \(total)").monospacedDigit() }.font(DS.TypeStyle.meta)
            GeometryReader { geo in
                ZStack(alignment:.leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule().fill(DS.accent).frame(width:geo.size.width * fraction)
                }
            }.frame(height:8).animation(still ? nil : .spring(response:0.6,dampingFraction:0.8),value:fraction)
        }
    }
    private var servicesCard:some View {
        let queues = model.sites.filter { model.running.contains($0.worker) }.count
        let total = model.sites.count
        return VStack(alignment:.leading,spacing:14) {
            Text("Entorno").font(.headline)
            meter("Sitios activos",liveCount,total)
            meter("Colas activas",queues,total)
            meter("Correos leídos",min(mailbox.opened.count,mailbox.items.count),mailbox.items.count)
            Button { page = 4 } label: { StatusPill(live:model.smtp.isEmpty,port:1025,service:"SMTP") }.buttonStyle(.plain)
        }.panel()
    }
    var overview:some View {
        VStack(alignment:.leading,spacing:18) {
            if updates.release?.state == "ready" {
                Button { page = 14 } label: { Label(updates.status,systemImage:"arrow.down.circle.fill") }
                    .buttonStyle(LynkoButton())
            }
            heroCard
            servicesCard
            VStack(alignment:.leading,spacing:DS.Space.s) {
                Row("Entorno local") { Button("Ver sitios") { page = 1 } }
                if model.sites.isEmpty { Text("Agrega una carpeta de Laravel para iniciar tu primer sitio.").foregroundColor(.secondary) }
                ForEach(Array(model.sites.prefix(5))) { site in environmentRow(site) }
            }.panel()
            if !model.startupFailures.isEmpty { FailureList(model:model).panel() }
        }
    }
    @State private var palette = false
    @AppStorage("lastSite") private var selectedRoot = ""
    private var commands:[LynkoCommand] {
        var list = pages.indices.map { i in
            LynkoCommand(id:"page-\(i)",title:pages[i],hint:"Sección",icon:icons[i]) { page = i }
        }
        for site in model.sites {
            list.append(LynkoCommand(id:site.root,title:site.name,hint:site.root,icon:"folder") {
                query = ""
                selectedRoot = site.root
                page = 1
            })
        }
        list.append(LynkoCommand(id:"add",title:"Agregar sitio",hint:"⌘N",icon:"plus") { page = 1; model.add(php) })
        list.append(LynkoCommand(id:"start",title:"Iniciar todos los sitios",hint:"Acción",icon:"play.fill") { model.startSites(automatic:false) })
        list.append(LynkoCommand(id:"stop",title:"Detener todos los servidores",hint:"Acción",icon:"stop.fill") { stopServers(model,tools) })
        list.append(LynkoCommand(id:"update",title:"Buscar actualizaciones",hint:"Acción",icon:"arrow.down.circle") { page = 14; updates.check() })
        list.append(LynkoCommand(id:"settings",title:"Ajustes",hint:"⌘,",icon:"gearshape",perform:showPreferences))
        return list
    }
    var shortcutButtons:some View {
        Group {
            Button("Paleta de comandos") { palette = true }.keyboardShortcut("k")
            Button("Nuevo sitio") { page = 1; model.add(php) }.keyboardShortcut("n")
            ForEach(0..<9) { i in
                Button(pages[i]) { page = i }.keyboardShortcut(KeyEquivalent(Character(String(i+1))))
            }
            Button("Depurador") { page = 10 }.keyboardShortcut("d",modifiers:[.command,.shift])
            Button("Doctor y Monitor") { page = 15 }.keyboardShortcut("h",modifiers:[.command,.shift])
            Button("Dumps") { page = 9 }.keyboardShortcut("m",modifiers:[.command,.shift])
            Button("Integraciones") { page = 11 }.keyboardShortcut("i",modifiers:[.command,.shift])
        }.frame(width:0,height:0).clipped().opacity(0)
    }
    var extra:some View {
        ExtraPanels(tools:tools,model:model,php:$php,page:page)
    }
    @ViewBuilder var content: some View {
        switch page {
        case 3,5:
            if page == 3 { extra; Text("Cada trabajador procesa la cola predeterminada real del proyecto. Verifica su configuración antes de iniciar.") }
            if model.sites.isEmpty { Text("Agrega la carpeta raíz de un proyecto Laravel en Sitios.") }
            ForEach(model.sites) { site in card(site) }
        case 2:
            extra
            VStack(alignment:.leading,spacing:DS.Space.m) {
            Text("Ejecutable para nuevos sitios")
            TextField("Ruta de PHP",text:$php)
            Button("Seleccionar PHP…") { if let path = choose(false) { php = path } }
            Text("Los sitios en Automático utilizan esta preferencia. Si escribes php, Lynko buscará una instalación local al iniciar.")
            }.panel()
        case 6...12: extra
        case 15: DoctorMonitorPanel(model:model,tools:tools)
        case 14: UpdatesPanel(center:updates,model:model)
        default:
            LynkoLogo(size:112)
            Text("Lynko " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "") + " · Rust y SwiftUI")
            Text("Desarrollo local sin complicaciones.").foregroundColor(.secondary)
            Button("Buscar actualizaciones") { page = 14; updates.check() }
            Text("Aplicación independiente para desarrollo local en macOS Monterey 12.7.6 o posterior.")
            Button("Crear respaldo de persistencia") {
                do {
                    let folder = local("Backups")
                    let name = "Lynko-" + String(Int(Date().timeIntervalSince1970)) + ".sqlite"
                    let target = folder.appendingPathComponent(name)
                    let saved = try PersistenceStore.shared.backup(destination: target)
                    persistenceNotice = "Respaldo SQLite verificado. No incluye contraseñas del Keychain, correos ni runtimes."
                    NSWorkspace.shared.activateFileViewerSelecting([saved])
                } catch { persistenceNotice = error.localizedDescription }
            }
            if !persistenceNotice.isEmpty { Text(persistenceNotice).font(DS.TypeStyle.meta).foregroundColor(.secondary).textSelection(.enabled) }
            Button("Revisar permisos locales") { securityFindings = LynkoSecurityAudit.inspect() }
            ForEach(securityFindings, id: \.self) { finding in Text(finding).font(DS.TypeStyle.meta).foregroundColor(.orange) }
            Button("Mostrar datos locales") { NSWorkspace.shared.open(dataDir) }
        }
    }
    func card(_ s: Site) -> some View {
        let busy = model.running.contains(s.worker)
        let managed = model.processes.first(where:{ $0.port == (page == 3 ? s.worker : s.port) })
        return VStack(alignment:.leading,spacing:10) {
                Text(s.name).font(DS.TypeStyle.section)
                Text(s.root).font(DS.TypeStyle.mono).foregroundColor(.secondary).textSelection(.enabled)
                if let managed {
                    Label("PID \(managed.pid) · \(managed.state) · \(Int(managed.uptime)) s",
                          systemImage:managed.state == "healthy" || managed.state == "running" ? "checkmark.circle" : "exclamationmark.triangle")
                        .font(DS.TypeStyle.meta)
                    if let reason = managed.lastError { Text(reason).font(DS.TypeStyle.meta).foregroundColor(.orange) }
                }
                if page == 3 {
                    HStack {
                        Button(busy ? "Detener cola" : "Iniciar cola") { model.toggle(s,true) }
                            .disabled(model.starting.contains(s.worker))
                        Button("Reiniciar cola") { model.stopJob(s.worker) { model.startPHP(s,queue:true) } }
                            .disabled(!model.processes.contains(where:{ $0.port == s.worker && !["failed","stopped"].contains($0.state) }) || model.starting.contains(s.worker))
                        Button("Registro") { NSWorkspace.shared.open(URL(fileURLWithPath:s.log)) }
                    }
                } else {
                    HStack {
                        Button("Iniciar / detener PHP") { model.toggle(s,false) }
                            .disabled(model.starting.contains(s.port))
                        Button("Reiniciar PHP") { model.stopJob(s.port) { model.startPHP(s,queue:false) } }
                            .disabled(!model.processes.contains(where:{ $0.port == s.port && !["failed","stopped"].contains($0.state) }) || model.starting.contains(s.port))
                        Button("Registro de procesos") { NSWorkspace.shared.open(URL(fileURLWithPath:s.log)) }.disabled(!fm.fileExists(atPath:s.log))
                    }
                    Button("Registros de Laravel") { NSWorkspace.shared.open(URL(fileURLWithPath:s.root + "/storage/logs")) }
                }
            }.panel()
    }
}
