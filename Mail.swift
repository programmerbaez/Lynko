import SwiftUI
import AppKit
import WebKit
import Darwin
import CryptoKit
import UserNotifications

extension Site {
    var mailDomain:String {
        let digest = SHA256.hash(data:Data(root.utf8))
        let tag = digest.prefix(8).map { String(format:"%02x",$0) }.joined()
        return "faro-" + tag + ".test"
    }
}

struct Envelope:Decodable,Identifiable,Equatable {
    let id:String
    let project:String?
    let subject:String
    let sender:String
    let recipient:String
    let time:Double
    var file:URL { inbox.appendingPathComponent(id) }
}
struct LetterBody:Decodable {
    let text:String
    let html:String
    let headers:String
    let files:[String]
    let shortened:Int
}
private func mailData(_ mode:String,_ args:[String]) throws -> Data {
    let task = Process()
    let pipe = Pipe()
    task.executableURL = URL(fileURLWithPath:"/usr/bin/perl")
    task.arguments = [resources.appendingPathComponent("mail.pl").path,mode] + args
    if mode == "index" {
        var env = ProcessInfo.processInfo.environment
        env["FARO_MAIL_SITES"] = settings.path
        task.environment = env
    }
    task.standardOutput = pipe
    task.standardInput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
    return data
}
final class MailStore:ObservableObject {
    @Published private(set) var items:[Envelope] = []
    @Published var error = ""
    @Published private(set) var opened = Set(UserDefaults.standard.stringArray(forKey:"openedMail") ?? [])
    private let queue = DispatchQueue(label:"dev.baez.Faro.inbox",qos:.utility)
    private var observer:DispatchSourceFileSystemObject?
    private var scheduled:DispatchWorkItem?
    private var cache:[String:Envelope] = [:]
    private var known:Set<String>?
    @Published var requestedID:String?
    @Published private(set) var assignments = UserDefaults.standard.dictionary(forKey:"mailAssignments") as? [String:String] ?? [:]
    @Published var alerts = UserDefaults.standard.bool(forKey:"mailAlerts")
    func setAlerts(_ value:Bool) {
        alerts = value
        UserDefaults.standard.set(value,forKey:"mailAlerts")
        guard value else { return }
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) { allowed, err in
            DispatchQueue.main.async {
                if !allowed {
                    self.setAlerts(false)
                    self.error = err?.localizedDescription ?? "Permite las notificaciones de Lynko en Preferencias del Sistema."
                }
            }
        }
    }
    func assign(_ item:Envelope,to root:String?) {
        assignments[item.id] = root
        UserDefaults.standard.set(assignments,forKey:"mailAssignments")
    }
    private func notify(_ msg:Envelope,count:Int) {
        guard alerts else { return }
        let content = UNMutableNotificationContent()
        let project = msg.project.map { URL(fileURLWithPath:$0).lastPathComponent } ?? "Sin asignar"
        content.title = "Lynko · " + project
        content.body = count == 1 ? "Nuevo correo de prueba" : "\(count) correos nuevos"
        content.sound = .default
        content.userInfo = ["mail":msg.id]
        content.threadIdentifier = project
        let request = UNNotificationRequest(identifier:msg.id,content:content,trigger:nil)
        UNUserNotificationCenter.current().add(request) { err in
            if let err = err { self.fail(err) }
        }
    }
    init() {
        queue.async { [weak self] in
            guard let owner = self else { return }
            do {
                try fm.createDirectory(at:inbox,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let fd = Darwin.open(inbox.path,O_EVTONLY)
                if fd >= 0 {
                    let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.delete],queue:owner.queue)
                    watch.setEventHandler { [weak self] in self?.schedule() }
                    watch.setCancelHandler { Darwin.close(fd) }
                    owner.observer = watch
                    watch.resume()
                }
                owner.index()
            } catch { owner.fail(error) }
        }
    }
    deinit { observer?.cancel() }
    private func fail(_ e:Error) {
        DispatchQueue.main.async { self.error = e.localizedDescription }
    }
    private func schedule() {
        scheduled?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.index() }
        scheduled = job
        queue.asyncAfter(deadline:.now()+0.25,execute:job)
    }
    func reload() {
        queue.async { self.cache.removeAll(); self.index() }
    }
    private func index() {
        do {
            let names = try fm.contentsOfDirectory(atPath:inbox.path)
            let ids = Set(names.filter { $0.lowercased().hasSuffix(".eml") })
            let missing = ids.subtracting(cache.keys)
            if missing.isEmpty && ids.count == cache.count && !ids.isEmpty { return }
            cache = cache.filter { ids.contains($0.key) }
            let paths = missing.map { inbox.appendingPathComponent($0).path }
            for i in stride(from:0,to:paths.count,by:120) {
                let data = try mailData("index",Array(paths[i..<min(i+120,paths.count)]))
                let batch = try JSONDecoder().decode([Envelope].self,from:data)
                for item in batch { cache[item.id] = item }
            }
            let fresh = known.map { ids.subtracting($0) } ?? Set<String>()
            known = ids
            let sorted = cache.values.sorted { a,b in a.time == b.time ? a.id > b.id : a.time > b.time }
            DispatchQueue.main.async {
                if self.assignments.keys.contains(where:{ !ids.contains($0) }) {
                    self.assignments = self.assignments.filter { ids.contains($0.key) }
                    UserDefaults.standard.set(self.assignments,forKey:"mailAssignments")
                }
                let arrivals = sorted.filter { fresh.contains($0.id) }
                for group in Dictionary(grouping:arrivals,by:{ $0.project }).values {
                    if let msg = group.first { self.notify(msg,count:group.count) }
                }
                if self.items != sorted { self.items = sorted }
                if !self.opened.isSubset(of:ids) {
                    self.opened.formIntersection(ids)
                    self.saveFlags()
                }
            }
        } catch { fail(error) }
    }
    private func saveFlags() { UserDefaults.standard.set(Array(opened),forKey:"openedMail") }
    func mark(_ id:String,_ read:Bool) {
        if read { opened.insert(id) } else { opened.remove(id) }
        saveFlags()
    }
    func trash(_ item:Envelope) {
        queue.async {
            do { try fm.trashItem(at:item.file,resultingItemURL:nil); self.schedule() }
            catch { self.fail(error) }
        }
    }
    func export(_ item:Envelope,_ attachment:Int?,_ label:String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = label
        guard panel.runModal() == .OK, let url = panel.url, url != item.file else { return }
        queue.async {
            do {
                let data:Data
                if let n = attachment { data = try mailData("attachment",[item.file.path,String(n)]) }
                else { data = try Data(contentsOf:item.file) }
                try data.write(to:url,options:.atomic)
            } catch { self.fail(error) }
        }
    }
}
struct MailPanel:View {
    @ObservedObject var store:MailStore
    @ObservedObject var model:Model
    @State private var search = ""
    @State private var unread = false
    @State private var selected:Envelope?
    @State private var config = false
    @State private var matches:[Envelope] = []
    @State private var filter = "*"
    @State private var counts:[String:Int] = [:]
    private var site:Site? { model.sites.first { $0.root == filter } }
    private func route(_ item:Envelope) -> String {
        let key = store.assignments[item.id] ?? item.project ?? ""
        return model.sites.contains(where:{ $0.root == key }) ? key : ""
    }
    private func reveal() {
        guard let id = store.requestedID, let msg = store.items.first(where:{ $0.id == id }) else { return }
        store.requestedID = nil
        filter = route(msg)
        config = false
        search = ""
        unread = false
        selected = msg
        store.mark(id,true)
        update()
    }
    private func update() {
        var totals = [String:Int]()
        for item in store.items { totals[route(item),default:0] += 1 }
        counts = totals
        if filter != "*" && !filter.isEmpty && site == nil { filter = "*" }
        if let msg = selected, filter != "*", route(msg) != filter { selected = nil }
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        matches = store.items.filter { msg in
            if filter != "*" && route(msg) != filter { return false }
            if unread && store.opened.contains(msg.id) { return false }
            if term.isEmpty { return true }
            return msg.subject.localizedCaseInsensitiveContains(term) ||
                msg.sender.localizedCaseInsensitiveContains(term) ||
                msg.recipient.localizedCaseInsensitiveContains(term)
        }
        if let active = selected, !store.items.contains(where:{ $0.id == active.id }) { selected = nil }
    }
    var body:some View {
        VStack(spacing:0) {
            projects
            toolbar
            if !model.smtp.isEmpty { Text(model.smtp).foregroundColor(.orange).padding(6) }
            if !store.error.isEmpty {
                HStack { Text(store.error).foregroundColor(.orange); Button("Cerrar") { store.error = "" } }
            }
            Divider()
            HStack(spacing:0) {
                mailbox
                Divider()
                if let msg = selected {
                    Reader(store:store,item:msg).id(msg.id)
                } else {
                    VStack(spacing:10) {
                        Image(systemName:"envelope.open").font(.largeTitle).foregroundColor(.secondary)
                        Text(store.items.isEmpty ? "Esperando el primer correo" : "Selecciona un correo").font(DS.TypeStyle.section)
                        Text("SMTP local · 127.0.0.1:1025").foregroundColor(.secondary)
                        Button("Configurar Laravel") { config = true }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }
        }.onAppear { update(); reveal() }
        .onChange(of:filter) { _ in update() }
        .onChange(of:model.sites.map { $0.root }) { _ in update() }
        .onChange(of:store.assignments) { _ in update() }
        .onChange(of:store.requestedID) { _ in reveal() }
        .onChange(of:search) { _ in update() }
        .onChange(of:unread) { _ in update() }
        .onChange(of:store.items) { _ in update(); reveal() }
        .onChange(of:store.opened) { _ in if unread { update() } }
        .sheet(isPresented:$config) { settingsView }
    }
    private var projects:some View {
        HStack {
            Picker("Proyecto",selection:$filter) {
                Text("Todos (\(store.items.count))").tag("*")
                ForEach(model.sites) { s in
                    Text("\(s.name) (\(counts[s.root] ?? 0))").tag(s.root)
                }
                Text("Sin asignar (\(counts[""] ?? 0))").tag("")
            }.frame(maxWidth:330)
            Spacer()
            Toggle("Notificaciones",isOn:Binding(get:{ store.alerts },set:{ store.setAlerts($0) }))
                .toggleStyle(.switch)
        }.padding(.horizontal,DS.Space.m).padding(.top,10)
    }
    private var toolbar:some View {
        HStack {
            TextField("Asunto, remitente o destinatario",text:$search).frame(maxWidth:280)
            Toggle("Sin leer",isOn:$unread)
            Spacer()
            Button { store.reload() } label: { Image(systemName:"arrow.clockwise") }.buttonStyle(LynkoButton(.icon)).help("Reindexar bandeja")
            Button("Finder") { NSWorkspace.shared.open(inbox) }
            Button("SMTP y Laravel") { config = true }
        }.padding(DS.Space.m)
    }
    private var mailbox:some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if matches.isEmpty { Text("Sin mensajes en esta vista").foregroundColor(.secondary).padding() }
                ForEach(matches) { msg in
                    MailRow(item:msg,project:model.sites.first(where:{ $0.root == route(msg) })?.name ?? "Sin asignar",active:selected?.id == msg.id,read:store.opened.contains(msg.id)) {
                        selected = msg
                        store.mark(msg.id,true)
                    }.contextMenu {
                        Button("Detectar automáticamente") { store.assign(msg,to:nil) }
                        Button("Sin asignar") { store.assign(msg,to:"") }
                        Divider()
                        ForEach(model.sites) { s in
                            Button("Asignar a " + s.name) { store.assign(msg,to:s.root) }
                        }
                    }
                    Divider()
                }
            }
        }.frame(width:254).background(DS.inset)
    }
    private var configuration:String {
        guard let s = site else { return mailConfig }
        return mailConfig.components(separatedBy:"MAIL_FROM_ADDRESS=")[0] + "MAIL_EHLO_DOMAIN=" + s.mailDomain
    }
    private var settingsView:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Correo de desarrollo").font(DS.TypeStyle.page)
            Text("Reemplaza estas claves en tu .env local. Comprueba MAIL_URL y ejecuta php artisan config:clear.")
            if let s = site {
                Button("Copiar identificador de " + s.name) { copyText("MAIL_EHLO_DOMAIN=" + s.mailDomain) }
                Text("Conserva tu remitente. Si el SMTP local ya funciona, solo agrega el identificador.")
            }
            Text(configuration).font(DS.TypeStyle.code).textSelection(.enabled).panel()
            HStack {
                Button("Copiar configuración") { copyText(configuration) }
                Button("Enviar prueba") {
                    Tools.shared.script("correo","test-mail.sh",[site?.mailDomain ?? "localhost"])
                    config = false
                }.disabled(!model.smtp.isEmpty)
                Spacer()
                Button("Listo") { config = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(DS.Space.xl).frame(width:490)
    }
}
struct MailRow:View {
    let item:Envelope
    let project:String
    let active:Bool
    let read:Bool
    let select:()->Void
    var body:some View {
        Button(action:select) {
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Circle().fill(read ? Color.clear : DS.accent).frame(width:7,height:7)
                    Text(item.subject).fontWeight(read ? .regular : .semibold).lineLimit(1)
                    Spacer()
                }
                Text(project).font(DS.TypeStyle.meta).foregroundColor(DS.accent).lineLimit(1)
                Text(item.sender).lineLimit(1).foregroundColor(.secondary)
                Text(Date(timeIntervalSince1970:item.time),format:.dateTime.day().month().hour().minute()).font(DS.TypeStyle.meta).foregroundColor(.secondary)
            }.padding(DS.Space.m).contentShape(Rectangle()).background(active ? DS.selection : Color.clear)
        }.buttonStyle(.plain)
    }
}
struct Reader:View {
    @ObservedObject var store:MailStore
    let item:Envelope
    @State private var letter:LetterBody?
    @State private var problem = ""
    @State private var tab = 0
    private func load() {
        let path = item.file.path
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let data = try mailData("detail",[path])
                let parsed = try JSONDecoder().decode(LetterBody.self,from:data)
                DispatchQueue.main.async { letter = parsed }
            } catch { DispatchQueue.main.async { problem = error.localizedDescription } }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text(item.subject).font(DS.TypeStyle.page).lineLimit(2).textSelection(.enabled)
            Text("De  " + item.sender).lineLimit(1).textSelection(.enabled)
            Text("Para  " + item.recipient).foregroundColor(.secondary).lineLimit(1).textSelection(.enabled)
            actions
            Divider()
            if let data = letter { contents(data) }
            else if !problem.isEmpty { Text(problem).foregroundColor(.orange) }
            else { ProgressView() }
            Spacer(minLength:0)
        }.padding(DS.Space.l).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .onAppear { load() }
    }
    private var actions:some View {
        HStack {
            Menu("Acciones") {
                Button("Abrir original en Mail") { NSWorkspace.shared.open(item.file) }
                Button("Guardar .eml…") { store.export(item,nil,item.id) }
                Button("Copiar asunto") { copyText(item.subject) }
                Button("Copiar destinatario") { copyText(item.recipient) }
                Button(store.opened.contains(item.id) ? "Marcar sin leer" : "Marcar leído") {
                    store.mark(item.id,!store.opened.contains(item.id))
                }
            }.fixedSize()
            if let data = letter, !data.files.isEmpty {
                Menu("Adjuntos (\(data.files.count))") {
                    ForEach(data.files.indices,id:\.self) { n in
                        Button(data.files[n]) { store.export(item,n,data.files[n]) }
                    }
                }.fixedSize()
            }
            Spacer()
            Button {
                if confirm("Mover a la papelera",item.subject) { store.trash(item) }
            } label: { Image(systemName:"trash") }.buttonStyle(LynkoButton(.icon)).help("Mover mensaje a la papelera")
        }
    }
    private func contents(_ data:LetterBody) -> some View {
        VStack(alignment:.leading,spacing:10) {
            Picker("Vista",selection:$tab) {
                Text("Texto").tag(0)
                if !data.html.isEmpty { Text("HTML").tag(1) }
                Text("Cabeceras").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            if data.shortened != 0 { Text("Vista abreviada. El archivo original conserva el mensaje completo.").font(DS.TypeStyle.meta) }
            if tab == 1 {
                PrivateHTML(html:data.html)
            } else {
                ScrollView {
                    Text(tab == 2 ? data.headers : data.text)
                        .font(tab == 2 ? DS.TypeStyle.mono : DS.TypeStyle.body)
                        .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }
    }
}
struct PrivateHTML:NSViewRepresentable {
    let html:String
    class BlockLinks:NSObject,WKNavigationDelegate {
        func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
            let local = navigationAction.request.url?.absoluteString == "about:blank"
            decisionHandler(local && navigationAction.navigationType == .other ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> BlockLinks { BlockLinks() }
    func makeNSView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate = context.coordinator
        let prefix = """
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'; frame-src 'none'">
        <style>body{font:14px -apple-system;overflow-wrap:anywhere}img,table{max-width:100%}</style>
        """
        view.loadHTMLString(prefix + html,baseURL:nil)
        return view
    }
    func updateNSView(_ view:WKWebView,context:Context) {}
    static func dismantleNSView(_ view:WKWebView,coordinator:BlockLinks) { view.stopLoading() }
}
