import SwiftUI
import AppKit
import WebKit

struct Glass: NSViewRepresentable {
    func makeNSView(context:Context) -> NSVisualEffectView {
        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .followsWindowActiveState
        return effect
    }
    func updateNSView(_ view:NSVisualEffectView,context:Context) {}
}
struct Surface:ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorScheme) private var scheme
    func body(content:Content) -> some View {
        let shape = RoundedRectangle(cornerRadius:22,style:.continuous)
        let dark = scheme == .dark
        let base = solid ? Color(nsColor:.controlBackgroundColor) : (dark ? Color.black.opacity(0.22) : Color.white.opacity(0.62))
        return content.frame(maxWidth:.infinity,alignment:.leading).padding(DS.Space.l)
            .background(shape.fill(base).shadow(color:DS.shadow,radius:8,y:3))
            .overlay(shape.strokeBorder(Color.white.opacity(dark ? 0.09 : 0.7)).allowsHitTesting(false))
    }
}
/// Fondo cálido detrás del cristal.
struct AuroraBackdrop:View {
    let translucent:Bool
    @Environment(\.colorScheme) private var scheme
    var body:some View {
        let dark = scheme == .dark
        let top = dark ? Color(red:0.27,green:0.26,blue:0.24) : Color(red:0.80,green:0.78,blue:0.75)
        let bottom = dark ? Color(red:0.11,green:0.11,blue:0.10) : Color(red:0.90,green:0.88,blue:0.85)
        return ZStack {
            if translucent { Glass() }
            LinearGradient(colors:[top,bottom],startPoint:.top,endPoint:.bottom).opacity(translucent ? 0.82 : 1)
            RadialGradient(colors:[Color(red:0.36,green:0.50,blue:0.17).opacity(0.45),.clear],center:.bottomLeading,startRadius:0,endRadius:520)
            RadialGradient(colors:[Color.white.opacity(dark ? 0.16 : 0.5),.clear],center:.trailing,startRadius:0,endRadius:430)
        }.ignoresSafeArea()
    }
}
struct CircleButton:View {
    let icon:String
    let help:String
    let action:()->Void
    var body:some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:14,weight:.semibold)).frame(width:36,height:36)
                .background(Circle().fill(Color.primary.opacity(0.10))).contentShape(Circle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}
struct DockButton:View {
    let icon:String
    let help:String
    let colors:[Color]
    var badge = 0
    var active = false
    var iconColor = Color.white
    let action:()->Void
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body:some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:15,weight:.semibold)).foregroundColor(iconColor)
                .frame(width:36,height:36)
                .background(Circle().fill(LinearGradient(colors:colors,startPoint:.top,endPoint:.bottom)))
                .overlay(alignment:.topTrailing) {
                    if badge > 0 {
                        Text(String(badge)).font(.system(size:10,weight:.bold)).foregroundColor(.white)
                            .padding(.horizontal,5).padding(.vertical,2).background(Capsule().fill(Color.red))
                    }
                }
                .overlay(alignment:.bottom) { if active { Circle().fill(Color.primary).frame(width:4,height:4).offset(y:5) } }
        }.buttonStyle(.plain)
            .scaleEffect(hover && !still ? 1.12 : 1).offset(y:hover && !still ? -2 : 0)
            .onHover { value in withAnimation(still ? nil : .spring(response:0.35,dampingFraction:0.65)) { hover = value } }
            .help(help).accessibilityLabel(help)
    }
}
extension View {
    func panel() -> some View { modifier(Surface()) }
}
struct RailItem:View {
    let title:String
    let icon:String
    let selected:Bool
    let badge:Int
    let expanded:Bool
    let height:CGFloat
    let action:()->Void
    @State private var hover = false
    var body:some View {
        Button(action:action) {
            HStack(spacing:DS.Space.s) {
                Image(systemName:icon).font(.system(size:min(height * 0.46,21),weight:.semibold)).frame(width:expanded ? 30 : 46)
                    .overlay(alignment:.topTrailing) { if badge > 0 && !expanded { Circle().fill(Color.red).frame(width:8,height:8).offset(x:-4,y:-3) } }
                if expanded {
                    Text(title).font(DS.TypeStyle.body.weight(.semibold)).lineLimit(1)
                    Spacer(minLength:2)
                    if badge > 0 {
                        Text(String(badge)).font(DS.TypeStyle.meta.bold()).monospacedDigit()
                            .padding(.horizontal,7).padding(.vertical,2).background(Capsule().fill(Color.primary.opacity(0.18)))
                    }
                }
            }.padding(.horizontal,expanded ? 6 : 0).frame(height:min(height - 3,46)).frame(maxWidth:.infinity)
                .background(Capsule().fill(Color.primary.opacity(selected ? 0.22 : (hover ? 0.10 : 0))))
                .frame(height:height).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.help(title).accessibilityLabel(title)
    }
}
struct Metric:View {
    let title:String
    let value:Int
    let symbol:String
    let context:String
    var body:some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            HStack { Image(systemName:symbol).foregroundColor(DS.accent); Text(title).foregroundColor(.secondary) }
            Text(String(value)).font(DS.TypeStyle.count).monospacedDigit()
            Text(context).font(DS.TypeStyle.meta).foregroundColor(.secondary)
        }.panel()
    }
}
struct LocalPreview:NSViewRepresentable {
    let url:URL
    class Policy:NSObject,WKNavigationDelegate {
        let url:URL
        init(_ value:URL) { url = value }
        func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
            let dest = navigationAction.request.url
            let allowed = dest?.scheme == url.scheme && dest?.host == url.host && dest?.port == url.port
            decisionHandler(allowed ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Policy { Policy(url) }
    func makeNSView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url:url))
        return view
    }
    func updateNSView(_ view:WKWebView,context:Context) {}
    static func dismantleNSView(_ view:WKWebView,coordinator:Policy) { view.stopLoading() }
}
struct SiteBrowser:View {
    @ObservedObject var model:Model
    @ObservedObject var tools:Tools
    let php:String
    @Binding var page:Int
    @Binding var query:String
    @AppStorage("glass") private var glass = true
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @AppStorage("lastSite") var chosen = ""
    @AppStorage("nodePath") var node = "/opt/local/bin/node"
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var tab = 0
    @State private var preview = false
    @State private var showBatchImporter = false
    @State private var refreshID = UUID()
    var matches:[Site] {
        model.sites.filter { query.isEmpty || $0.root.localizedCaseInsensitiveContains(query) || $0.host.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var body:some View {
        let sites = matches
        let current = sites.first { $0.id == chosen } ?? sites.first
        return HStack(spacing:0) {
            VStack(spacing:0) {
                HStack {
                    Text("PROYECTOS").font(DS.TypeStyle.meta.bold())
                    Spacer()
                    Text(String(sites.count)).monospacedDigit()
                }.foregroundColor(.secondary).padding(14)
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(sites) { site in
                            Button { chosen = site.id } label: {
                                HStack(spacing:DS.Space.s) {
                                    Text(site.name).foregroundColor(current?.id == site.id ? DS.accent : .primary).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    StatusPill(live:model.running.contains(site.port),port:site.port,compact:true)
                                }.padding(DS.Space.s).contentShape(Rectangle())
                                    .modifier(HoverRow(selected:current?.id == site.id))
                            }.buttonStyle(.plain).help(site.root)
                        }
                    }.padding(.horizontal,9)
                }
                Divider()
                VStack(spacing:DS.Space.xs) {
                    Button { model.add(php) } label: {
                        Label("Agregar sitio",systemImage:"plus").frame(maxWidth:.infinity)
                    }.buttonStyle(LynkoButton(.primary))
                    Button { showBatchImporter = true } label: {
                        Label("Analizar proyectos",systemImage:"folder.badge.gearshape").frame(maxWidth:.infinity)
                    }.buttonStyle(LynkoButton())
                }.padding(DS.Space.s)
            }.frame(width:204).background(projectBackground)
            Divider()
            if let s = current {
                VStack(spacing:0) {
                    HStack(spacing:20) {
                        ForEach(0..<3) { i in
                            Button { withAnimation(still ? nil : .easeOut(duration:0.18)) { tab = i } } label: {
                                Text(["General","Información","Herramientas"][i]).fontWeight(tab == i ? .semibold : .regular)
                                    .padding(.vertical,13)
                                    .overlay(alignment:.bottom) { if tab == i { Capsule().fill(DS.accent).frame(height:2).matchedGeometryEffect(id:"tab",in:underline) } }
                            }.buttonStyle(.plain)
                        }
                        Spacer()
                    }.padding(.horizontal,20)
                    Divider()
                    ScrollView {
                        VStack(alignment:.leading,spacing:DS.Space.l) {
                            summary(s)
                            if tab == 0 { configuration(s) }
                            else if tab == 1 { information(s) }
                            else { utilities(s) }
                        }.padding(20)
                    }.id(s.id)
                }.onChange(of:s.id) { _ in preview = false }
            } else {
                if query.isEmpty { SiteDrop(model:model,php:php).frame(maxWidth:.infinity,maxHeight:.infinity) }
                else {
                    VStack { Text("Sin resultados").font(DS.TypeStyle.section); Button("Limpiar búsqueda") { query = "" } }
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }
        }
        .sheet(isPresented:$showBatchImporter) {
            ProjectBatchImporter(model:model,php:php)
        }
    }
    @ViewBuilder var projectBackground:some View {
        if glass && !reduced { Color.primary.opacity(0.05) }
        else { Color(nsColor:.controlBackgroundColor) }
    }
    private func startLabel(_ site:Site,_ live:Bool) -> String {
        if model.starting.contains(site.port) { return "Buscando PHP…" }
        return live ? "Detener" : "Iniciar"
    }
    func summary(_ s:Site) -> some View {
        let live = model.running.contains(s.port)
        return VStack(alignment:.leading,spacing:DS.Space.m) {
            HStack {
                VStack(alignment:.leading,spacing:DS.Space.xs) {
                    Text(s.name).font(DS.TypeStyle.page).lineLimit(1).truncationMode(.middle)
                    StatusPill(live:live,port:s.port)
                }
                Spacer()
                Button(startLabel(s,live)) { model.toggle(s,false) }.buttonStyle(LynkoButton(.primary)).disabled(model.starting.contains(s.port))
                Menu("Acciones") {
                    Button("Abrir en el navegador") { NSWorkspace.shared.open(URL(string:s.url)!) }.disabled(!live)
                    Button("Copiar URL") { copyText(s.url) }
                    Button("Mostrar en Finder") { NSWorkspace.shared.open(URL(fileURLWithPath:s.root)) }
                    Divider()
                    Button("Eliminar sitio…",role:.destructive) {
                        if confirm("Eliminar " + s.name + " de Lynko","Se detendrán PHP, la cola, Node.js y los túneles asociados. Se retirará el registro y sus preferencias. No se borrarán los archivos del proyecto. El servicio HTTPS compartido se detendrá y podrás iniciarlo de nuevo.") {
                            model.removeSite(s)
                        }
                    }
                }.fixedSize()
            }
            if tab == 0 {
                Divider()
                HStack {
                    Toggle("Vista previa",isOn:$preview).toggleStyle(.switch).disabled(!live)
                    Spacer()
                    Button("Abrir sitio") { NSWorkspace.shared.open(URL(string:s.url)!) }.disabled(!live)
                }
                if live && preview {
                    VStack(spacing:0) {
                        HStack {
                            Image(systemName:"globe").foregroundColor(.secondary)
                            Text(s.url).font(DS.TypeStyle.mono).textSelection(.enabled)
                            Spacer()
                            Button { refreshID = UUID() } label: { Image(systemName:"arrow.clockwise") }.buttonStyle(LynkoButton(.icon)).help("Recargar vista previa")
                        }.padding(DS.Space.s).background(DS.hover)
                        LocalPreview(url:URL(string:s.url)!).id(refreshID).frame(height:240)
                    }.cornerRadius(DS.Radius.m).overlay(RoundedRectangle(cornerRadius:DS.Radius.m).strokeBorder(DS.hairline))
                }
            }
        }.panel()
    }
    func change(_ s:Site,_ path:String) {
        var sites = model.sites
        if let i = sites.firstIndex(where:{ $0.id == s.id }) { sites[i].php = path; model.error = ""; model.save(sites) }
    }
    @State private var phpExecutables:[String] = []
    private func findPHP() {
        PHPResolver.list(php) { paths in phpExecutables = paths }
    }
    private func phpLabel(_ path:String) -> String {
        if path == "php" || path.isEmpty { return "Automático" }
        if path.contains("/Herd/bin/") { return "Herd · " + URL(fileURLWithPath:path).lastPathComponent }
        if path.hasPrefix(local("Runtimes/php").path + "/") {
            let version = URL(fileURLWithPath:path).deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            return "PHP " + version
        }
        return URL(fileURLWithPath:path).lastPathComponent
    }
    private func phpSelectionLabel(_ s:Site) -> String {
        guard s.php == "php" else { return phpLabel(s.php) }
        if let version = model.phpVersions[s.port] { return "Automático · PHP " + version }
        return "Automático"
    }
    private func phpBusy(_ s:Site) -> Bool {
        model.starting.contains(s.port) || model.starting.contains(s.worker) ||
        model.running.contains(s.port) || model.running.contains(s.worker)
    }
    func configuration(_ s:Site) -> some View {
        VStack(alignment:.leading,spacing:13) {
            Row("Versión de PHP") {
                Menu(phpSelectionLabel(s)) {
                    Button("Automático") { change(s,"php") }
                    Divider()
                    ForEach(phpExecutables,id:\.self) { path in
                        Button(phpLabel(path)) { change(s,path) }.help(path)
                    }
                    Button("Volver a buscar PHP") { findPHP() }
                    Button("Elegir ejecutable…") { if let path = choose(false) { change(s,path) } }
                }.fixedSize().disabled(phpBusy(s)).help(s.php).onAppear { findPHP() }
            }
            SiteStartupSwitch(site:s).id(s.id)
            if let resolved = model.phpPaths[s.port] {
                Text(resolved).font(DS.TypeStyle.mono).foregroundColor(.secondary).textSelection(.enabled)
            }
            Row("Node.js global") { Button(node) { page = 6 }.buttonStyle(LynkoButton()).font(DS.TypeStyle.mono).lineLimit(1).truncationMode(.middle) }
            Row("Carpeta") { Button(s.root) { NSWorkspace.shared.open(URL(fileURLWithPath:s.root)) }.buttonStyle(LynkoButton()).font(DS.TypeStyle.mono).lineLimit(1).truncationMode(.middle).help(s.root) }
            Row("URL local") { Link(s.url,destination:URL(string:s.url)!).font(DS.TypeStyle.mono) }
        }.panel()
    }
    func information(_ s:Site) -> some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            Text("Entorno del proyecto").font(DS.TypeStyle.section)
            Row("Carpeta") { Text(s.root).font(DS.TypeStyle.mono).textSelection(.enabled) }
            Row("PHP") { Text(phpSelectionLabel(s)).font(DS.TypeStyle.mono).textSelection(.enabled) }
            Divider()
            ForEach(["artisan","vendor/autoload.php","public/index.php",".env","package.json"],id:\.self) { file in
                let ok = fm.fileExists(atPath:s.root + "/" + file)
                Label(file,systemImage:ok ? "checkmark.circle.fill" : "minus.circle").foregroundColor(ok ? .primary : .secondary)
            }
            Divider()
            Text("Dominio propuesto").font(DS.TypeStyle.meta).foregroundColor(.secondary)
            Text(s.secure).font(DS.TypeStyle.code).textSelection(.enabled)
            Button("Gestionar HTTPS") { page = 7 }
        }.panel()
    }
    func utilities(_ s:Site) -> some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            Button(model.running.contains(s.worker) ? "Detener cola" : "Iniciar cola") { model.toggle(s,true) }
            Divider()
            Button("Abrir en VS Code") { tools.start("open","/usr/bin/open",["-a","Visual Studio Code",s.root]) }
            Button("Abrir Terminal") { tools.start("open","/usr/bin/open",["-a","Terminal",s.root]) }
            Button("Registros de Laravel") { NSWorkspace.shared.open(URL(fileURLWithPath:s.root + "/storage/logs")) }
        }.panel()
    }
}


private struct ProjectBatchImporter:View {
    @ObservedObject var model:Model
    let php:String
    @Environment(\.dismiss) private var dismiss
    @State private var root = ""
    @State private var projects = [URL]()
    @State private var selected = Set<String>()
    @State private var scanning = false
    @State private var importing = false
    @State private var processed = 0
    @State private var totalCount = 0
    @State private var result = ""
    private func scan(_ path:String) {
        scanning = true
        root = path
        projects = []
        selected = []
        result = ""
        let folder = URL(fileURLWithPath:path,isDirectory:true).resolvingSymlinksInPath().standardizedFileURL
        var found = [URL]()
            let keys:[URLResourceKey] = [.isDirectoryKey,.isSymbolicLinkKey]
            let ignored:Set<String> = [".git","vendor","node_modules","storage","Pods",".idea",".vscode","cache"]
            if fm.fileExists(atPath:folder.appendingPathComponent("artisan").path) {
                found.append(folder)
            } else if let enumerator = fm.enumerator(at:folder,includingPropertiesForKeys:keys,options:[.skipsHiddenFiles,.skipsPackageDescendants]) {
                while let candidate = enumerator.nextObject() as? URL {
                    let values = try? candidate.resourceValues(forKeys:Set(keys))
                    guard values?.isDirectory == true else { continue }
                    if ignored.contains(candidate.lastPathComponent) {
                        enumerator.skipDescendants()
                        continue
                    }
                    if fm.fileExists(atPath:candidate.appendingPathComponent("artisan").path) {
                        found.append(candidate.resolvingSymlinksInPath().standardizedFileURL)
                        enumerator.skipDescendants()
                    }
                }
            }
            var seen = Set<String>()
            projects = found.filter { seen.insert($0.resolvingSymlinksInPath().standardizedFileURL.path).inserted }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            selected = Set(projects.filter { candidate in
                !model.sites.contains(where:{ URL(fileURLWithPath:$0.root).resolvingSymlinksInPath().standardizedFileURL.path == candidate.resolvingSymlinksInPath().standardizedFileURL.path })
            }.map { $0.resolvingSymlinksInPath().standardizedFileURL.path })
            if projects.isEmpty { result = "No se encontraron proyectos Laravel dentro de la carpeta seleccionada ni sus subcarpetas." }
        scanning = false
    }
    private func importSelected() {
        guard !importing else { return }
        importing = true
        processed = 0
        let paths = projects.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }.filter { selected.contains($0) }
        totalCount = paths.count
        Task { @MainActor in
            var added = 0
            var skipped = 0
            for path in paths {
                let outcome = model.addProjects([path],php:php)
                added += outcome.added
                skipped += outcome.skipped
                processed += 1
                try? await Task.sleep(nanoseconds:70_000_000)
            }
            result = "Proceso terminado: \(added) integrados y \(skipped) omitidos."
            importing = false
            selected = []
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            HStack {
                VStack(alignment:.leading,spacing:DS.Space.xs) {
                    Text("Análisis de Proyectos").font(DS.TypeStyle.page)
                    Text("Busca recursivamente proyectos Laravel dentro de la carpeta y sus subcarpetas.")
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName:"xmark") }.buttonStyle(LynkoButton(.icon))
            }
            Divider()
            HStack {
                VStack(alignment:.leading,spacing:DS.Space.xs) {
                    Text("Carpeta raíz").font(DS.TypeStyle.meta.bold())
                    Text(root.isEmpty ? "Ninguna carpeta seleccionada" : root)
                        .font(DS.TypeStyle.mono).foregroundColor(.secondary).lineLimit(2).textSelection(.enabled)
                }
                Spacer()
                Button("Seleccionar…") {
                    if let path = choose(true) { scan(path) }
                }.disabled(importing || scanning)
            }.padding(DS.Space.m).background(DS.inset).cornerRadius(DS.Radius.m)
            HStack {
                Text("Proyectos detectados").font(DS.TypeStyle.section)
                Spacer()
                Text("\(projects.count)").foregroundColor(.secondary).monospacedDigit()
            }
            if projects.isEmpty {
                VStack(spacing:DS.Space.s) {
                    Image(systemName:"folder.badge.questionmark").font(.largeTitle).foregroundColor(.secondary)
                    Text(root.isEmpty ? "Selecciona una carpeta para comenzar." : "No hay proyectos compatibles para mostrar.")
                        .foregroundColor(.secondary)
                }.frame(maxWidth:.infinity,minHeight:150)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(projects,id:\.path) { candidate in
                            let path = candidate.resolvingSymlinksInPath().standardizedFileURL.path
                            let registered = model.sites.contains(where:{ URL(fileURLWithPath:$0.root).resolvingSymlinksInPath().standardizedFileURL.path == path })
                            HStack(spacing:DS.Space.s) {
                                if registered {
                                    Image(systemName:"checkmark.circle.fill").foregroundColor(.green)
                                } else {
                                    Toggle("",isOn:Binding(get:{ selected.contains(path) },set:{ value in
                                        if value { selected.insert(path) } else { selected.remove(path) }
                                    })).labelsHidden().toggleStyle(.checkbox).disabled(importing)
                                }
                                VStack(alignment:.leading,spacing:2) {
                                    Text(candidate.lastPathComponent).fontWeight(.medium)
                                    Text(path).font(DS.TypeStyle.meta).foregroundColor(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(registered ? "Ya integrado" : "Laravel")
                                    .font(DS.TypeStyle.meta).foregroundColor(registered ? .secondary : DS.accent)
                            }.padding(.vertical,8)
                            Divider()
                        }
                    }
                }.frame(minHeight:130,maxHeight:230)
            }
            if importing {
                ProgressView(value:Double(processed),total:Double(max(1,totalCount)))
                Text("Integrando proyectos… \(processed)").font(DS.TypeStyle.meta).foregroundColor(.secondary)
            }
            if !result.isEmpty {
                Text(result).font(DS.TypeStyle.meta).foregroundColor(.secondary).textSelection(.enabled)
            }
            Divider()
            HStack {
                Text("\(selected.count) seleccionados").foregroundColor(.secondary)
                Spacer()
                Button("Cerrar") { dismiss() }.disabled(importing)
                Button("Integrar proyectos") { importSelected() }
                    .buttonStyle(LynkoButton(.primary))
                    .disabled(importing || selected.isEmpty)
            }
        }.padding(DS.Space.xl).frame(width:560,height:500)
    }
}

private struct SiteDrop:View {
    @ObservedObject var model:Model
    let php:String
    @State private var targeted = false
    var body:some View {
        VStack(spacing:DS.Space.m) {
            Image(systemName:"folder.badge.plus").font(.largeTitle).foregroundColor(DS.accent)
            Text("Arrastra un proyecto Laravel aquí").font(DS.TypeStyle.section)
            Text("Elige la carpeta que contiene artisan.").foregroundColor(.secondary)
            Button("Seleccionar carpeta…") { model.add(php) }.buttonStyle(LynkoButton(.primary))
        }.padding(DS.Space.xl).frame(maxWidth:.infinity,minHeight:220)
            .background(RoundedRectangle(cornerRadius:DS.Radius.l).fill(targeted ? DS.selection : Color.clear))
            .overlay(RoundedRectangle(cornerRadius:DS.Radius.l).strokeBorder(DS.accent.opacity(targeted ? 1 : 0.5),style:StrokeStyle(lineWidth:1.5,dash:[7,5])))
            .onDrop(of:["public.file-url"],isTargeted:$targeted) { providers in
                guard providers.count == 1, let provider = providers.first else {
                    model.error = "Suelta una sola carpeta por vez."
                    return false
                }
                provider.loadDataRepresentation(forTypeIdentifier:"public.file-url") { data,_ in
                    DispatchQueue.main.async {
                        guard let bytes = data, let url = URL(dataRepresentation:bytes,relativeTo:nil), url.isFileURL else {
                            model.error = "No se pudo leer la carpeta."
                            return
                        }
                        model.add(php,folder:url.resolvingSymlinksInPath().path)
                    }
                }
                return true
            }.padding(DS.Space.xl)
    }
}
