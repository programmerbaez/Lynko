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
    func add(_ php: String, folder:String? = nil) {
        guard let path = folder ?? choose(true) else { return }
        guard fm.fileExists(atPath: path + "/artisan") else { error = "Selecciona una carpeta con artisan"; return }
        guard !sites.contains(where: { $0.root == path }) else { error = "El sitio ya está registrado"; return }
        guard let port = (UInt16(8100)...UInt16(9999)).first(where: { p in !sites.contains { $0.port == p } }) else { return }
        let added = Site(root:path,port:port,php:php)
        save(sites + [added])
        if sites.contains(where:{ $0.id == path }) && Startup.enabled && Startup.includes(added) {
            startPHP(added,queue:false)
        }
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

    func removeSite(_ site:Site) {
        let port = site.port
        let worker = site.worker
        launchIDs.removeValue(forKey:port)
        launchIDs.removeValue(forKey:worker)
        starting.remove(port)
        starting.remove(worker)
        _ = job_state(port,true)
        _ = job_state(worker,true)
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
    let pages = ["General","Sitios","PHP","Servicios","Correo","Registros","Node.js","Dominios","Expose","Dumps","Depurador","Integraciones","Atajos","Acerca de","Actualizaciones"]
    let icons = ["square.grid.2x2","globe","terminal","server.rack","envelope","doc.text","hexagon","lock.shield","network","tray.full","ladybug","puzzlepiece","keyboard","info.circle","arrow.down.circle"]
    let clock = Timer.publish(every:2,on:.main,in:.common).autoconnect()
    @State private var query = ""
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
        HStack(spacing:0) {
            navigation
            VStack(spacing:0) {
                header
                Divider()
                ZStack {
                    activePage.id(page).transition(changePage)
                }.animation(still ? nil : .easeOut(duration:0.18),value:page)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(LinearGradient(colors:[reduced ? Color.clear : DS.wash,.clear],startPoint:.topLeading,endPoint:.bottomTrailing))
                .background(Color(nsColor:.windowBackgroundColor))
        }.frame(minWidth:935,minHeight:610)
            .preferredColorScheme(appearance == "claro" ? .light : (appearance == "oscuro" ? .dark : nil))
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
    var navigation:some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                LynkoLogo(size:32)
                Text("Lynko").font(DS.TypeStyle.page)
                Spacer()
            }.padding(.horizontal,18).padding(.top,25).frame(height:76)
            ScrollView {
                VStack(spacing:2) {
                    ForEach([0,1,2,6,7,8,3,4,9,10,5,12,11,14,13],id:\.self) { i in
                        if i == 1 || i == 3 || i == 9 {
                            Text(i == 1 ? "DESARROLLO" : (i == 3 ? "SERVICIOS" : "HERRAMIENTAS"))
                                .font(DS.TypeStyle.meta.bold()).tracking(0.8).foregroundColor(.secondary)
                                .frame(maxWidth:.infinity,alignment:.leading).padding(.leading,DS.Space.m).padding(.top,DS.Space.l).padding(.bottom,DS.Space.xs)
                        }
                        RailItem(title:pages[i],icon:icons[i],selected:i == page,badge:badge(i)) { withAnimation(still ? nil : .easeOut(duration:0.18)) { page = i } }
                    }
                }.padding(.horizontal,10).padding(.bottom,DS.Space.s)
            }
            Divider()
            Button { page = 4 } label: {
                StatusPill(live:model.smtp.isEmpty,port:1025,service:"SMTP").padding(DS.Space.m)
            }.buttonStyle(.plain)
        }.frame(width:200).background(backdrop)
    }
    @ViewBuilder var backdrop:some View {
        if glass && !reduced { Glass() }
        else { Color(nsColor:.controlBackgroundColor) }
    }
    var header:some View {
        HStack(spacing:14) {
            Text(pages[page]).font(DS.TypeStyle.page)
            Spacer()
            if page == 1 {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundColor(.secondary)
                    TextField("Buscar sitio o carpeta",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(LynkoButton(.icon)).help("Limpiar búsqueda") }
                }.padding(7).frame(width:254).background(DS.hover).cornerRadius(DS.Radius.s)
                Button { model.add(php) } label: { Image(systemName:"plus") }.buttonStyle(LynkoButton(.icon)).help("Agregar sitio (⌘N)")
            } else if page == 0 {
                Button(action:showPreferences) { Image(systemName:"gearshape") }.buttonStyle(LynkoButton(.icon)).help("Ajustes (⌘,)")
            } else if page == 4 {
                Text(mailbox.items.count == 1 ? "1 mensaje" : "\(mailbox.items.count) mensajes").foregroundColor(.secondary)
            }
            Button { palette = true } label: {
                Label("⌘K",systemImage:"magnifyingglass").font(DS.TypeStyle.meta)
            }.help("Paleta de comandos (⌘K)")
        }.padding(.horizontal,22).frame(height:DS.header)
    }
    private var notifications:some View {
        VStack(alignment:.trailing,spacing:DS.Space.s) {
            if !model.error.isEmpty { notice(model.error,true) }
            if !tools.status.isEmpty { notice(tools.status,false) }
        }.frame(maxWidth:390).padding(DS.Space.l)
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
            Button("Detener PHP") { model.stopPHP() }.disabled(model.running.isEmpty && model.starting.isEmpty)
        }
    }
    private func environmentRow(_ site:Site) -> some View {
        let live = model.running.contains(site.port)
        return HStack(spacing:DS.Space.m) {
            Image(systemName:"folder").foregroundColor(.secondary)
            Text(site.name).lineLimit(1).help(site.root)
            Spacer()
            StatusPill(live:live,port:site.port)
            Button { NSWorkspace.shared.open(URL(string:site.url)!) } label: {
                Image(systemName:"arrow.up.right.square")
            }.buttonStyle(LynkoButton(.icon)).help("Abrir " + site.url).disabled(!live)
            Button { model.toggle(site,false) } label: {
                Image(systemName:live ? "stop.fill" : "play.fill")
            }.buttonStyle(LynkoButton(.icon)).help((live ? "Detener " : "Iniciar ") + site.name).disabled(model.starting.contains(site.port))
        }.padding(DS.Space.s).modifier(HoverRow(selected:false))
    }
    var overview:some View {
        VStack(alignment:.leading,spacing:18) {
            if updates.release?.state == "ready" {
                Button { page = 14 } label: { Label(updates.status,systemImage:"arrow.down.circle.fill") }
                    .buttonStyle(LynkoButton())
            }
            HStack(spacing:DS.Space.m) {
                Metric(title:"Sitios",value:model.sites.count,symbol:"globe",context:"\(liveCount) activos")
                Metric(title:"Procesos PHP",value:model.running.count,symbol:"terminal",context:"\(model.running.count - liveCount) en cola")
                Metric(title:"Correos",value:mailbox.items.count,symbol:"envelope",context:"\(unreadCount) sin leer")
            }
            quickActions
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
        case 14: UpdatesPanel(center:updates,model:model)
        default:
            LynkoLogo(size:112)
            Text("Lynko " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "") + " · Rust y SwiftUI")
            Text("Desarrollo local sin complicaciones.").foregroundColor(.secondary)
            Button("Buscar actualizaciones") { page = 14; updates.check() }
            Text("Aplicación independiente para desarrollo local en macOS Monterey 12.7.6 o posterior.")
            Button("Mostrar datos locales") { NSWorkspace.shared.open(dataDir) }
        }
    }
    func card(_ s: Site) -> some View {
        let busy = model.running.contains(s.worker)
        return VStack(alignment:.leading,spacing:10) {
                Text(s.name).font(DS.TypeStyle.section)
                Text(s.root).font(DS.TypeStyle.mono).foregroundColor(.secondary).textSelection(.enabled)
                if page == 3 {
                    Button(busy ? "Detener cola" : "Iniciar cola") { model.toggle(s,true) }
                } else {
                    Button("Registro de procesos") { NSWorkspace.shared.open(URL(fileURLWithPath:s.log)) }.disabled(!fm.fileExists(atPath:s.log))
                    Button("Registros de Laravel") { NSWorkspace.shared.open(URL(fileURLWithPath:s.root + "/storage/logs")) }
                }
            }.panel()
    }
}
