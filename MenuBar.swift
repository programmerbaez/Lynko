import UserNotifications
import AppKit
import Darwin
import SwiftUI

enum Startup {
    static var enabled:Bool { (UserDefaults.standard.object(forKey:"autoSites") as? Bool) ?? true }
    static func key(_ site:Site) -> String { "startSite:" + site.root }
    static func includes(_ site:Site) -> Bool {
        (UserDefaults.standard.object(forKey:key(site)) as? Bool) ?? true
    }
}
struct StartupPreferences:View {
    @AppStorage("autoSites") private var enabled = true
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Inicio y segundo plano").font(DS.TypeStyle.section)
            Toggle("Iniciar sitios al abrir Lynko",isOn:$enabled).toggleStyle(.switch)
            Text("Puedes excluir proyectos en Sitios. Al cerrar la ventana, los servidores siguen activos. Para finalizar, usa Salir de Lynko (⌘Q).")
                .foregroundColor(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }
}
struct SiteStartupSwitch:View {
    @AppStorage("autoSites") private var enabled = true
    @AppStorage private var included:Bool
    init(site:Site) {
        _included = AppStorage(wrappedValue:true,Startup.key(site))
    }
    var body:some View {
        Toggle("Iniciar al abrir Lynko",isOn:$included).toggleStyle(.switch)
            .disabled(!enabled).help(enabled ? "Se aplicará al volver a abrir Lynko" : "Activa el inicio de sitios en Ajustes")
    }
}
struct FailureList:View {
    @ObservedObject var model:Model
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Label("Sitios con problemas",systemImage:"exclamationmark.triangle").foregroundColor(.orange)
            ForEach(model.sites) { site in
                if let reason = model.startupFailures[site.id] {
                    HStack {
                        Text(site.name).bold()
                        Spacer()
                        Button("Reintentar") {
                            if model.processes.contains(where:{ $0.port == site.port && $0.state == "degraded" }) {
                                model.stopJob(site.port) { model.startPHP(site,queue:false) }
                            } else { model.startPHP(site,queue:false) }
                        }
                    }
                    Text(reason).font(DS.TypeStyle.meta).foregroundColor(.secondary)
                }
            }
        }
    }
}
extension Model {
    func startSites(automatic:Bool) {
        if automatic && !Startup.enabled { return }
        for site in sites where !automatic || Startup.includes(site) {
            startPHP(site,queue:false)
        }
    }
    func stopPHP(completion:(()->Void)? = nil) {
        launchGeneration += 1
        launchIDs.removeAll()
        starting.removeAll()
        for site in sites { Tools.shared.stop("tunnel-\(site.port)") }
        processLifecycleQueue.async {
            let failure = message(shutdown_jobs())
            DispatchQueue.main.async {
                self.running.removeAll()
                self.phpPaths.removeAll()
                self.phpVersions.removeAll()
                self.processes = []
                if !failure.isEmpty { self.error = "Cierre de procesos: " + failure }
                completion?()
            }
        }
    }
}

// A template silhouette keeps the cat visible on both light and dark menu bars.
private func menuIcon() -> NSImage {
    let image = NSImage(size:NSSize(width:20,height:18),flipped:false) { _ in
        NSColor.black.setFill()
        let head = NSBezierPath()
        head.move(to:NSPoint(x:2,y:9))
        head.line(to:NSPoint(x:1,y:17))
        head.line(to:NSPoint(x:7,y:13))
        head.curve(to:NSPoint(x:13,y:13),controlPoint1:NSPoint(x:9,y:13.6),controlPoint2:NSPoint(x:11,y:13.6))
        head.line(to:NSPoint(x:19,y:17))
        head.line(to:NSPoint(x:18,y:9))
        head.curve(to:NSPoint(x:10,y:1),controlPoint1:NSPoint(x:20,y:4),controlPoint2:NSPoint(x:14,y:1))
        head.curve(to:NSPoint(x:2,y:9),controlPoint1:NSPoint(x:6,y:1),controlPoint2:NSPoint(x:0,y:4))
        head.close()
        head.windingRule = .evenOdd
        for x in [CGFloat(4.5),CGFloat(11.5)] {
            head.appendOval(in:NSRect(x:x,y:7,width:4,height:2.5))
        }
        head.appendOval(in:NSRect(x:9,y:4,width:2,height:1.5))
        head.fill()
        return true
    }
    image.isTemplate = true
    return image
}


private final class MenuAction:NSMenuItem {
    var callback:(()->Void)?
    @objc func runAction(_ sender:Any?) { callback?() }
}

final class Delegate:NSObject,NSApplicationDelegate,NSMenuDelegate,NSWindowDelegate,UNUserNotificationCenterDelegate {
    private let model = Model()
    private let updates = UpdateCenter()
    private let mailbox = MailStore()
    private let tools = Tools.shared
    private var window:NSWindow?
    private var status:NSStatusItem?
    private var polling:Timer?
    private var updateTimer:Timer?
    private var phpList:[String] = []
    private var scanning = false
    private var quitting = false

    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        UNUserNotificationCenter.current().delegate = self
        configureMainMenu()
        let page = Binding<Int>(get:{ [weak self] in self?.model.page ?? 0 },
                                set:{ [weak self] value in self?.model.page = value })
        let view = Dashboard(updates:updates,model:model,mailbox:mailbox,page:page)
        let main = NSWindow(contentViewController:NSHostingController(rootView:view))
        main.title = "Lynko"
        main.styleMask = [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView]
        main.titlebarAppearsTransparent = true
        main.titleVisibility = .hidden
        main.isMovableByWindowBackground = true
        main.isReleasedWhenClosed = false
        main.delegate = self
        main.setContentSize(NSSize(width:1050,height:690))
        main.center()
        main.setFrameAutosaveName("LynkoMain")
        window = main
        let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.image = menuIcon()
        item.button?.toolTip = "Lynko"
        item.button?.setAccessibilityLabel("Lynko")
        let menu = NSMenu(title:"Lynko")
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        status = item
        show(0)
        reloadPHP()
        model.startSites(automatic:true)
        polling = Timer.scheduledTimer(withTimeInterval:5,repeats:true) { [weak self] _ in
            guard let owner = self else { return }
            if owner.model.processes.contains(where:{ ["healthy","running","degraded","starting","stopping"].contains($0.state) }) {
                owner.model.refresh()
            }
            if !owner.tools.tasks.isEmpty { owner.tools.refresh() }
        }
        updates.automatic()
        updateTimer = Timer.scheduledTimer(withTimeInterval:3600,repeats:true) { [weak self] _ in self?.updates.automatic() }
    }

    private func configureMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(title:"Lynko",action:nil,keyEquivalent:"")
        let appMenu = NSMenu(title:"Lynko")
        appItem.submenu = appMenu
        main.addItem(appItem)
        add(appMenu,"Ajustes…",",") { showPreferences() }
        appMenu.addItem(.separator())
        add(appMenu,"Salir de Lynko","q") { NSApp.terminate(nil) }
        NSApp.mainMenu = main
    }

    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler done:@escaping (UNNotificationPresentationOptions)->Void) {
        done([.banner,.sound])
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler done:@escaping ()->Void) {
        let id = response.notification.request.content.userInfo["mail"] as? String
        DispatchQueue.main.async {
            self.mailbox.requestedID = id
            self.show(4)
            done()
        }
    }
    private func show(_ page:Int) {
        model.page = page
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps:true)
        window?.makeKeyAndOrderFront(nil)
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if quitting { return true }
        sender.orderOut(nil)
        return false
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        show(model.page)
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if quitting { return .terminateNow }
        quitting = true
        var phpShutdownComplete = false
        model.stopPHP { phpShutdownComplete = true }
        for key in Array(tools.tasks.keys) { tools.stop(key) }

        let deadline = ProcessInfo.processInfo.systemUptime + 35
        func waitForServices() {
            for key in ["mysql","postgres","redis"] where tools.active(key) && !tools.stopping.contains(key) {
                tools.stop(key)
            }
            let active = tools.tasks.values.filter { $0.isRunning }
            if active.isEmpty && phpShutdownComplete, let failure = model.processShutdownError {
                self.quitting = false
                model.error = "No se cerró Lynko porque no se pudo confirmar el cierre de los procesos: " + failure
                sender.reply(toApplicationShouldTerminate:false)
                return
            }
            if active.isEmpty && phpShutdownComplete && model.processShutdownError == nil {
                tools.debugger("stop")
                mail_stop()
                polling?.invalidate()
                updateTimer?.invalidate()
                sender.reply(toApplicationShouldTerminate:true)
                return
            }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                if let failure = model.processShutdownError {
                    self.quitting = false
                    model.error = "No se cerró Lynko porque no se pudo confirmar el cierre de los procesos: " + failure
                    sender.reply(toApplicationShouldTerminate:false)
                    return
                }
                let initializing = ["mysql","postgres","redis"].first { key in
                    guard let process = tools.tasks[key], process.isRunning else { return false }
                    let markerURL = local(key + "/service.pid")
                    let marker = (try? String(contentsOf:markerURL,encoding:.utf8)) ?? ""
                    let attributes = try? FileManager.default.attributesOfItem(atPath:markerURL.path)
                    let modified = attributes?[.modificationDate] as? Date
                    let started = tools.startedAt[key] ?? .distantFuture
                    let settled = modified.map { $0.timeIntervalSince(started) >= -1 && Date().timeIntervalSince($0) >= 1 } ?? false
                    guard marker == String(process.processIdentifier), settled else { return true }
                    return false
                }
                if let initializing {
                    self.quitting = false
                    model.error = "No se cerró Lynko: " + initializing + " sigue en inicialización. Espera a que termine y vuelve a intentarlo."
                    sender.reply(toApplicationShouldTerminate:false)
                    return
                }
                for (key,process) in tools.tasks {
                    guard process.isRunning, tools.tasks[key] === process else { continue }
                    let pid = process.processIdentifier
                    if getpgid(pid) == pid, process.isRunning, tools.tasks[key] === process {
                        _ = Darwin.kill(-pid,SIGKILL)
                    } else if process.isRunning, tools.tasks[key] === process {
                        _ = Darwin.kill(pid,SIGKILL)
                    }
                }
                tools.debugger("stop")
                mail_stop()
                polling?.invalidate()
                updateTimer?.invalidate()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
                    sender.reply(toApplicationShouldTerminate:true)
                }
                return
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.15,execute:waitForServices)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.15,execute:waitForServices)
        return .terminateLater
    }

    func applicationWillTerminate(_ notification:Notification) {
        quitting = true
        polling?.invalidate()
        updateTimer?.invalidate()
        if let item = status { NSStatusBar.system.removeStatusItem(item) }
        model.stopPHP()
        tools.debugger("stop")
        mail_stop()
        tools.close()
    }
    private var preferred:String { UserDefaults.standard.string(forKey:"php") ?? "php" }
    private func reloadPHP() {
        guard !scanning else { return }
        scanning = true
        PHPResolver.list(preferred) { [weak self] paths in
            self?.phpList = paths
            self?.scanning = false
        }
    }
    @discardableResult
    private func add(_ menu:NSMenu,_ title:String,_ key:String = "",_ action:@escaping ()->Void) -> NSMenuItem {
        let item = MenuAction(title:title,action:#selector(MenuAction.runAction(_:)),keyEquivalent:key)
        item.target = item
        item.callback = action
        menu.addItem(item)
        return item
    }
    private func jump(_ menu:NSMenu,_ title:String,_ page:Int) {
        add(menu,title) { [weak self] in self?.show(page) }
    }
    private func dot(_ color:NSColor) -> NSImage {
        NSImage(size:NSSize(width:14,height:14),flipped:false) { _ in
            color.setFill()
            NSBezierPath(ovalIn:NSRect(x:2,y:2,width:10,height:10)).fill()
            return true
        }
    }
    private func submenu(_ menu:NSMenu,_ title:String) -> NSMenu {
        let item = NSMenuItem(title:title,action:nil,keyEquivalent:"")
        let child = NSMenu(title:title)
        child.autoenablesItems = false
        menu.addItem(item)
        item.submenu = child
        return child
    }
    private func siteItems(_ menu:NSMenu) {
        let count = model.sites.filter { model.running.contains($0.port) }.count
        let sites = submenu(menu,"Sitios activos · \(count)/\(model.sites.count)")
        jump(sites,"Gestionar sitios…",1)
        for site in model.sites {
            let live = model.running.contains(site.port)
            let pending = model.starting.contains(site.port)
            let managed = model.processes.contains { $0.port == site.port && !["failed","stopped"].contains($0.state) }
            let child = submenu(sites,site.name)
            let failed = model.startupFailures[site.id] != nil
            let color:NSColor = live ? .systemGreen : (pending || failed || managed ? .systemOrange : .systemGray)
            sites.items.last?.image = dot(color)
            add(child,"Abrir en el navegador") {
                if let url = URL(string:site.url) { NSWorkspace.shared.open(url) }
            }.isEnabled = live
            let title = pending ? "Iniciando…" : (managed ? "Detener" : "Iniciar")
            add(child,title) { [weak self] in self?.model.toggle(site,false) }.isEnabled = !pending
            add(child,"Mostrar carpeta") { NSWorkspace.shared.open(URL(fileURLWithPath:site.root)) }
            add(child,"Ver registro") { NSWorkspace.shared.open(URL(fileURLWithPath:site.log)) }
                .isEnabled = fm.fileExists(atPath:site.log)
        }
    }
    private func phpItems(_ menu:NSMenu) {
        let php = submenu(menu,"PHP predeterminado")
        let paths = ["php"] + phpList
        for path in paths {
            let file = URL(fileURLWithPath:path)
            var title = "Usar " + file.lastPathComponent
            if path == "php" { title = "Automático" }
            else if path.hasPrefix(local("Runtimes/php").path + "/") {
                title = "Usar PHP " + file.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            } else if path.contains("Herd/bin/") { title += " · Herd" }
            let item = add(php,title) {
                UserDefaults.standard.set(path,forKey:"php")
            }
            item.state = preferred == path ? .on : .off
            item.toolTip = path
        }
        php.addItem(.separator())
        jump(php,"Gestionar versiones…",2)
    }
    private func serviceItems(_ menu:NSMenu) {
        let services = submenu(menu,"Estado de servicios")
        add(services,"SMTP · 1025") { [weak self] in self?.show(4) }
            .image = dot(model.smtp.isEmpty ? .systemGreen : .systemOrange)
        for (key,title) in [("https","HTTPS"),("mysql","MySQL"),("postgres","PostgreSQL"),("redis","Redis")] {
            let item = add(services,title) { [weak self] in
                self?.tools.selectedLog = key
                self?.show(key == "https" ? 7 : 3)
            }
            let state = tools.state(key)
            let color:NSColor = state == "healthy" || state == "running" ? .systemGreen :
                (state == "degraded" || state == "stopping" || state == "starting" || state == "failed" ? .systemOrange : .systemGray)
            item.image = dot(color)
        }
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        model.refresh()
        reloadPHP()
        jump(menu,"Abrir Lynko",model.page)
        jump(menu,"Sitios",1)
        add(menu,"Agregar sitio…","n") { [weak self] in
            guard let owner = self else { return }
            owner.show(1)
            DispatchQueue.main.async { owner.model.add(owner.preferred) }
        }
        siteItems(menu)
        menu.addItem(.separator())
        jump(menu,"Dumps",9)
        jump(menu,"Correo · \(mailbox.items.count)",4)
        jump(menu,"Registros",5)
        jump(menu,"Servicios",3)
        serviceItems(menu)
        menu.addItem(.separator())
        add(menu,"Iniciar todos los sitios") { [weak self] in self?.model.startSites(automatic:false) }
            .isEnabled = !model.sites.isEmpty
        add(menu,"Detener sitios y colas") { [weak self] in self?.model.stopPHP() }
            .isEnabled = !model.running.isEmpty || !model.starting.isEmpty
        add(menu,"Detener todos los servidores…") { [weak self] in
            guard let owner = self else { return }
            stopServers(owner.model,owner.tools)
        }
        phpItems(menu)
        menu.addItem(.separator())
        add(menu,"Abrir carpeta de configuración") { NSWorkspace.shared.open(dataDir) }
        add(menu,"Ajustes…") { showPreferences() }
        add(menu,"Buscar actualizaciones…","u") { [weak self] in
            self?.show(14)
            self?.updates.check()
        }
        menu.addItem(.separator())
        add(menu,"Salir de Lynko") { NSApp.terminate(nil) }
    }
}

@main enum LynkoEntry {
    @MainActor
    static func main() {
        // Before SwiftUI creates its delegate, models, AppStorage, or SMTP.
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        do {
            umask(0o077)
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let other = NSWorkspace.shared.runningApplications.contains {
                ($0.bundleIdentifier == LynkoIdentity.previousBundleID || $0.bundleIdentifier == LynkoIdentity.bundleID) &&
                $0.processIdentifier != currentPID
            }
            if other {
                throw NSError(domain: LynkoIdentity.bundleID, code: 1, userInfo: [NSLocalizedDescriptionKey: "Cierra la otra instancia de Lynko o su versión anterior con ⌘Q antes de continuar."])
            }
            try LynkoIdentity.migrateStorage(in: support, checkStopped: LynkoIdentity.requireStoppedServices)
            try LynkoIdentity.migratePreferences(in: support)
        } catch {
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "No se pudo preparar el almacenamiento de Lynko"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return
        }
        LynkoApp.main()
    }
}

struct LynkoApp:App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body:some Scene {
        Settings { LynkoSettings() }
    }
}

func showPreferences() {
    NSApp.activate(ignoringOtherApps:true)
    NSApp.sendAction(Selector(("showPreferencesWindow:")),to:nil,from:nil)
}

struct LynkoSettings:View {
    @AppStorage("glass") private var glass = true
    @AppStorage("appearance") private var appearance = "sistema"
    @AppStorage("sidebarMode") private var sidebarMode = "cursor"
    @Environment(\.accessibilityReduceTransparency) private var reduced
    var body:some View {
        VStack(alignment:.leading,spacing:DS.Space.l) {
            Text("Ajustes").font(DS.TypeStyle.page)
            VStack(alignment:.leading,spacing:DS.Space.s) {
                Text("Apariencia").font(DS.TypeStyle.section)
                Text("Tema de la aplicación").foregroundColor(.secondary)
                Picker("Tema",selection:$appearance) {
                    Text("Seguir al sistema").tag("sistema")
                    Text("Claro").tag("claro")
                    Text("Oscuro").tag("oscuro")
                }.pickerStyle(.segmented).labelsHidden()
                Text("Barra lateral").foregroundColor(.secondary)
                Picker("Barra lateral",selection:$sidebarMode) {
                    Text("Solo iconos").tag("iconos")
                    Text("Al pasar el cursor").tag("cursor")
                    Text("Siempre abierta").tag("abierta")
                }.pickerStyle(.segmented).labelsHidden()
                Toggle("Transparencia en la navegación",isOn:$glass).toggleStyle(.switch).disabled(reduced)
                if reduced { Text("macOS tiene activada la opción Reducir transparencia.").foregroundColor(.secondary) }
            }.panel()
            StartupPreferences().panel()
        }.padding(DS.Space.xl).frame(width:460).tint(DS.accent)
            .preferredColorScheme(appearance == "claro" ? .light : (appearance == "oscuro" ? .dark : nil))
    }
}

func stopServers(_ model:Model,_ tools:Tools) {
    guard confirm("Detener servidores de desarrollo","Se detendrán sitios, colas, procesos de Node, HTTPS, túneles y bases de datos de Lynko. El correo local seguirá activo.") else { return }
    model.stopPHP()
    for key in Array(tools.tasks.keys) {
        if ["https","mysql","postgres","redis"].contains(key) || key.hasPrefix("node-") {
            tools.stop(key)
        }
    }
}
