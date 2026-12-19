import SwiftUI
import AppKit
import Darwin

let fm = FileManager.default
let dataDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Faro")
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
    let root: String
    let port: UInt16
    var php: String
    var id: String { root }
    var name: String { URL(fileURLWithPath: root).lastPathComponent }
    var url: String { "http://127.0.0.1:\(port)" }
    var worker: UInt16 { port + 20000 }
    var log: String { dataDir.appendingPathComponent("\(port).log").path }
}
final class Model: ObservableObject {
    @Published var page = 0
    @Published var startupFailures = [String:String]()
    var launchIDs = [UInt16:UUID]()
    @Published var sites = [Site]()
    @Published var starting = Set<UInt16>()
    @Published var phpPaths = [UInt16:String]()
    @Published var running = Set<UInt16>()
    @Published var error = ""
    @Published var smtp = ""
    var writable = true
    init() {
        umask(0o077)
        _ = PHPResolver.inherited
        setenv("PATH",toolPath,1)
        smtp = message(mail_start(inbox.path,1025))
        if fm.fileExists(atPath: settings.path) {
            do { sites = try JSONDecoder().decode([Site].self,from: Data(contentsOf: settings)) }
            catch { writable = false; self.error = "Revisa sites.json. " + error.localizedDescription }
        }
        refresh()
    }
    func save(_ next: [Site]) {
        guard writable else { error = "Revisa sites.json antes de guardar"; return }
        do {
            try JSONEncoder().encode(next).write(to: settings,options: .atomic)
            sites = next
            let ids = Set(next.map { $0.id })
            startupFailures = startupFailures.filter { ids.contains($0.key) }
        }
        catch { self.error = error.localizedDescription }
    }
    func add(_ php: String) {
        guard let path = choose(true) else { return }
        guard fm.fileExists(atPath: path + "/artisan") else { error = "Selecciona una carpeta con artisan"; return }
        guard !sites.contains(where: { $0.root == path }) else { error = "El sitio ya está registrado"; return }
        guard let port = (UInt16(8100)...UInt16(9999)).first(where: { p in !sites.contains { $0.port == p } }) else { return }
        let added = Site(root:path,port:port,php:php)
        save(sites + [added])
        if sites.contains(where:{ $0.id == path }) && Startup.enabled && Startup.includes(added) {
            startPHP(added,queue:false)
        }
    }
    func refresh() {
        var active = Set<UInt16>()
        for s in sites {
            for p in [s.port,s.worker] {
                if job_state(p,false) { active.insert(p) }
                else if running.contains(p) {
                    if p == s.port {
                        Tools.shared.stop("tunnel-\(p)")
                        startupFailures[s.id] = "PHP se detuvo. Consulta el registro."
                    }
                    error = s.name + " se detuvo. Consulta el registro."
                }
            }
        }
        if active != running { running = active; phpPaths = phpPaths.filter { active.contains($0.key) } }
    }
    func toggle(_ site: Site, _ queue: Bool) {
        let p = queue ? site.worker : site.port
        if running.contains(p) { if !queue { Tools.shared.stop("tunnel-\(p)") }; _ = job_state(p,true); running.remove(p) }
        else { startPHP(site,queue:queue); return }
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
    let pages = ["General","Sitios","PHP","Servicios","Correo","Registros","Node.js","Dominios","Expose","Dumps","Depurador","Integraciones","Atajos","Acerca de","Actualizaciones"]
    let icons = ["gearshape","globe","terminal","server.rack","envelope","doc.text","hexagon","lock.shield","network","tray.full","ladybug","puzzlepiece","keyboard","info.circle","arrow.down.circle"]
    let clock = Timer.publish(every:2,on:.main,in:.common).autoconnect()
    @State private var query = ""
    @AppStorage("glass") private var glass = true
    @Environment(\.accessibilityReduceTransparency) private var reduced
    let tints:[Color] = [.gray,.blue,.indigo,.red,.red,.gray,.green,.teal,.pink,.orange,.red,.blue,.blue,.gray,.blue]
    var body:some View {
        HStack(spacing:0) {
            navigation
            Divider()
            VStack(spacing:0) {
                header
                Divider()
                if !model.error.isEmpty { notice(model.error,true) }
                if !tools.status.isEmpty { notice(tools.status,false) }
                if page == 4 {
                    MailPanel(store:mailbox,model:model)
                } else if page == 1 {
                    SiteBrowser(model:model,tools:tools,php:php,page:$page,query:$query)
                } else {
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:18) {
                            if page == 0 { overview }
                            else if page == 2 || page == 6 || page == 3 || page == 5 { content }
                            else { VStack(alignment:.leading,spacing:14) { content }.panel() }
                        }.frame(maxWidth:860).padding(24).frame(maxWidth:.infinity)
                    }.id(page)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.windowBackgroundColor))
        }.frame(minWidth:935,minHeight:610)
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
            .background(shortcutButtons)
    }
    @State private var previousCount = 0
    var navigation:some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                LynkoLogo(size:36)
                Text("Lynko").font(.title2.bold())
                Spacer()
            }.padding(.horizontal,18).frame(height:58)
            ScrollView {
                VStack(spacing:2) {
                    ForEach([0,1,2,6,7,8,3,4,9,10,5,12,11,14,13],id:\.self) { i in
                        if i == 3 || i == 12 { Divider().padding(.vertical,6) }
                        RailItem(title:pages[i],icon:icons[i],tint:tints[i],selected:i == page) { page = i }
                    }
                }.padding(.horizontal,10).padding(.bottom,8)
            }
            Divider()
            Button { page = 4 } label: {
                HStack {
                    Circle().fill(model.smtp.isEmpty ? Color.green : Color.orange).frame(width:8,height:8)
                    Text(model.smtp.isEmpty ? "SMTP activo" : "SMTP inactivo")
                    Spacer()
                    Text("1025").foregroundColor(.secondary)
                }.font(.caption).padding(15)
            }.buttonStyle(.plain)
        }.frame(width:190).background(backdrop)
    }
    @ViewBuilder var backdrop:some View {
        if glass && !reduced { Glass() }
        else { Color(nsColor:.controlBackgroundColor) }
    }
    var header:some View {
        HStack(spacing:14) {
            Text(pages[page]).font(.system(size:19,weight:.semibold))
            Spacer()
            if page == 1 {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundColor(.secondary)
                    TextField("Buscar sitio o carpeta",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain) }
                }.padding(7).frame(width:254).background(Color.primary.opacity(0.065)).cornerRadius(7)
                Button { model.add(php) } label: { Image(systemName:"plus") }.help("Agregar sitio (⌘N)")
            } else if page == 0 {
                Button { page = 1; model.add(php) } label: { Label("Agregar sitio",systemImage:"plus") }.buttonStyle(.borderedProminent)
            } else if page == 4 {
                Text(mailbox.items.count == 1 ? "1 mensaje" : "\(mailbox.items.count) mensajes").foregroundColor(.secondary)
            }
        }.padding(.horizontal,22).frame(height:58)
    }
    func notice(_ value:String,_ warning:Bool) -> some View {
        HStack {
            Image(systemName:warning ? "exclamationmark.triangle.fill" : "info.circle").foregroundColor(warning ? .orange : .blue)
            Text(value).lineLimit(3).textSelection(.enabled)
            Spacer()
            Button { if warning { model.error = "" } else { tools.status = "" } } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
        }.padding(12).background(Color.primary.opacity(0.04))
    }
    var overview:some View {
        VStack(alignment:.leading,spacing:18) {
            if updates.release?.state == "ready" {
                Button { page = 14 } label: { Label(updates.status,systemImage:"arrow.down.circle.fill") }
                    .buttonStyle(.link)
            }
            HStack(spacing:12) {
                Metric(title:"Sitios",value:model.sites.count,symbol:"globe",tint:.blue)
                Metric(title:"Procesos PHP",value:model.running.count,symbol:"terminal",tint:.indigo)
                Metric(title:"Correos",value:mailbox.items.count,symbol:"envelope",tint:.red)
            }
            VStack(alignment:.leading,spacing:12) {
                HStack { Text("Entorno local").font(.headline); Spacer(); Button("Ver sitios") { page = 1 }.buttonStyle(.link) }
                if model.sites.isEmpty { Text("Agrega una carpeta de Laravel para iniciar tu primer sitio.").foregroundColor(.secondary) }
                ForEach(Array(model.sites.prefix(5))) { site in
                    Divider()
                    HStack {
                        let live = model.running.contains(site.port)
                        Circle().fill(live ? Color.green : Color.secondary).frame(width:7,height:7)
                        Text(site.name).lineLimit(1)
                        Spacer()
                        Text(site.url).foregroundColor(.secondary)
                        Button(live ? "Detener" : "Iniciar") { model.toggle(site,false) }.disabled(model.starting.contains(site.port))
                    }
                }
                Divider()
                HStack {
                    Button("Iniciar todos los sitios") { model.startSites(automatic:false) }.disabled(model.sites.isEmpty)
                    Button("Detener procesos PHP") { model.stopPHP() }.disabled(model.running.isEmpty && model.starting.isEmpty)
                }
            }.panel()
            StartupPreferences().panel()
            if !model.startupFailures.isEmpty {
                FailureList(model:model).panel()
            }
            VStack(alignment:.leading,spacing:12) {
                Text("Apariencia").font(.headline)
                Divider()
                Toggle("Transparencia en la navegación",isOn:$glass).toggleStyle(.switch).disabled(reduced)
                if reduced { Text("macOS tiene activada la opción Reducir transparencia.").foregroundColor(.secondary) }
            }.panel()
        }
    }
    var shortcutButtons:some View {
        Group {
            Button("Nuevo sitio") { page = 1; model.add(php) }.keyboardShortcut("n")
            ForEach(0..<9) { i in
                Button(pages[i]) { page = i }.keyboardShortcut(KeyEquivalent(Character(String(i+1))))
            }
            Button("Depurador") { page = 10 }.keyboardShortcut("d",modifiers:[.command,.shift])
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
            VStack(alignment:.leading,spacing:12) {
            Text("Ejecutable para nuevos sitios")
            TextField("Ruta de PHP",text:$php)
            Button("Seleccionar PHP…") { if let path = choose(false) { php = path } }
            Text("Los sitios en Automático utilizan esta preferencia. Si escribes php, Lynko buscará una instalación local al iniciar.")
            }.panel()
        case 6...12: extra
        case 14: UpdatesPanel(center:updates,activeJobs:!model.running.isEmpty || !model.starting.isEmpty || !tools.tasks.isEmpty)
        default:
            LynkoLogo(size:112)
            Text("Lynko " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "") + " · Rust y SwiftUI")
            Text("Local development, simplified.").foregroundColor(.secondary)
            Button("Buscar actualizaciones") { page = 14; updates.check() }
            Text("Aplicación independiente para desarrollo local en macOS Monterey 12.7.6 o posterior.")
            Button("Mostrar datos locales") { NSWorkspace.shared.open(dataDir) }
        }
    }
    func card(_ s: Site) -> some View {
        let busy = model.running.contains(s.worker)
        return GroupBox {
            VStack(alignment:.leading,spacing:10) {
                Text(s.name).font(.title3.bold())
                Text(s.root).foregroundColor(.secondary).textSelection(.enabled)
                if page == 3 {
                    Button(busy ? "Detener cola" : "Iniciar cola") { model.toggle(s,true) }
                } else {
                    Button("Registro de procesos") { NSWorkspace.shared.open(URL(fileURLWithPath:s.log)) }.disabled(!fm.fileExists(atPath:s.log))
                    Button("Registros de Laravel") { NSWorkspace.shared.open(URL(fileURLWithPath:s.root + "/storage/logs")) }
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(10)
        }
    }
}
