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
    func body(content:Content) -> some View {
        content.frame(maxWidth:.infinity,alignment:.leading).padding(16)
            .background(RoundedRectangle(cornerRadius:12,style:.continuous).fill(Color.primary.opacity(0.026)))
            .overlay(RoundedRectangle(cornerRadius:12,style:.continuous).strokeBorder(Color.primary.opacity(0.12)))
    }
}
extension View {
    func panel() -> some View { modifier(Surface()) }
}
struct Tile:View {
    let symbol:String
    let tint:Color
    var body:some View {
        Image(systemName:symbol).font(.system(size:13,weight:.medium)).foregroundColor(.white)
            .frame(width:23,height:23)
            .background(LinearGradient(colors:[tint.opacity(0.76),tint],startPoint:.top,endPoint:.bottom))
            .clipShape(RoundedRectangle(cornerRadius:6,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(Color.white.opacity(0.18)))
    }
}
struct RailItem:View {
    let title:String
    let icon:String
    let tint:Color
    let selected:Bool
    let action:()->Void
    @State private var hover = false
    var body:some View {
        Button(action:action) {
            HStack(spacing:10) {
                Tile(symbol:icon,tint:tint)
                Text(title).font(.system(size:13,weight:selected ? .semibold : .regular))
                Spacer()
            }.padding(.horizontal,8).frame(height:35).contentShape(Rectangle())
                .foregroundColor(selected ? .white : .primary)
                .background(RoundedRectangle(cornerRadius:8).fill(selected ? Color.blue : Color.primary.opacity(hover ? 0.07 : 0)))
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}
struct Metric:View {
    let title:String
    let value:Int
    let symbol:String
    let tint:Color
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack { Tile(symbol:symbol,tint:tint); Text(title).foregroundColor(.secondary) }
            Text(String(value)).font(.system(size:26,weight:.semibold,design:.rounded))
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
    @State private var tab = 0
    @State private var preview = false
    @State private var refreshID = UUID()
    var matches:[Site] {
        model.sites.filter { query.isEmpty || $0.root.localizedCaseInsensitiveContains(query) || $0.host.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var current:Site? { matches.first { $0.id == chosen } ?? matches.first }
    var body:some View {
        HStack(spacing:0) {
            VStack(spacing:0) {
                HStack {
                    Text("PROYECTOS").font(.caption.bold())
                    Spacer()
                    Text(String(matches.count)).monospacedDigit()
                }.foregroundColor(.secondary).padding(14)
                ScrollView {
                    LazyVStack(spacing:3) {
                        ForEach(matches) { site in
                            Button { chosen = site.id } label: {
                                HStack(spacing:8) {
                                    Circle().fill(model.running.contains(site.port) ? Color.green : Color.secondary.opacity(0.45)).frame(width:7,height:7)
                                    Text(site.name).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                }.padding(8).contentShape(Rectangle())
                                    .background(RoundedRectangle(cornerRadius:6).fill(Color.primary.opacity(current?.id == site.id ? 0.12 : 0)))
                            }.buttonStyle(.plain).help(site.root)
                        }
                    }.padding(.horizontal,9)
                }
                Divider()
                Button { model.add(php) } label: { Label("Agregar sitio",systemImage:"plus") }.padding(12)
            }.frame(width:204).background(projectBackground)
            Divider()
            if let s = current {
                VStack(spacing:0) {
                    HStack(spacing:20) {
                        ForEach(0..<3) { i in
                            Button { tab = i } label: {
                                Text(["General","Información","Herramientas"][i]).fontWeight(tab == i ? .semibold : .regular)
                                    .padding(.vertical,13)
                                    .overlay(Rectangle().fill(tab == i ? Color.blue : .clear).frame(height:2),alignment:.bottom)
                            }.buttonStyle(.plain)
                        }
                        Spacer()
                    }.padding(.horizontal,20)
                    Divider()
                    ScrollView {
                        VStack(alignment:.leading,spacing:16) {
                            summary(s)
                            if tab == 0 { configuration(s) }
                            else if tab == 1 { information(s) }
                            else { utilities(s) }
                        }.padding(20)
                    }.id(s.id)
                }.onChange(of:s.id) { _ in preview = false }
            } else {
                VStack(spacing:12) {
                    Image(systemName:"folder").font(.largeTitle).foregroundColor(.secondary)
                    Text(query.isEmpty ? "Agrega tu primer proyecto Laravel" : "Sin resultados").font(.headline)
                    if query.isEmpty { Text("Selecciona la carpeta que contiene artisan.").foregroundColor(.secondary) }
                    else { Button("Limpiar búsqueda") { query = "" } }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
    }
    @ViewBuilder var projectBackground:some View {
        if glass && !reduced { Glass().overlay(Color.blue.opacity(0.035)) }
        else { Color(nsColor:.controlBackgroundColor) }
    }
    func summary(_ s:Site) -> some View {
        let live = model.running.contains(s.port)
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text(s.name).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
                    Text(live ? "En ejecución  ·  \(s.port)" : "Detenido").foregroundColor(live ? .green : .secondary)
                }
                Spacer()
                Button(live ? "Detener" : "Iniciar") { model.toggle(s,false) }.buttonStyle(.borderedProminent)
                Menu("Acciones") {
                    Button("Abrir en el navegador") { NSWorkspace.shared.open(URL(string:s.url)!) }.disabled(!live)
                    Button("Copiar URL") { copyText(s.url) }
                    Button("Mostrar en Finder") { NSWorkspace.shared.open(URL(fileURLWithPath:s.root)) }
                    Divider()
                    Button("Desvincular…") {
                        if confirm("Desvincular " + s.name,"Se conservarán los archivos del proyecto. Retira antes el dominio local si lo agregaste.") {
                            model.save(model.sites.filter { $0.id != s.id })
                        }
                    }.disabled(live || model.running.contains(s.worker) || tools.active("https") || tools.active("node-\(s.port)") || tools.active("tunnel-\(s.port)"))
                }.fixedSize()
            }
            if tab == 0 {
                Divider()
                HStack {
                    Toggle("Vista previa",isOn:$preview).toggleStyle(.switch).disabled(!live)
                    Spacer()
                    if live && preview { Button("Recargar") { refreshID = UUID() } }
                    Button("Abrir sitio") { NSWorkspace.shared.open(URL(string:s.url)!) }.disabled(!live)
                }
                if live && preview {
                    LocalPreview(url:URL(string:s.url)!).id(refreshID).frame(height:240).cornerRadius(8)
                }
            }
        }.panel()
    }
    func change(_ s:Site,_ path:String) {
        var sites = model.sites
        if let i = sites.firstIndex(where:{ $0.id == s.id }) { sites[i].php = path; model.save(sites) }
    }
    private var phpExecutables:[String] {
        var result = [String]()
        if php.hasPrefix("/") && fm.isExecutableFile(atPath:php) { result.append(php) }
        let folder = local("Runtimes/php")
        let entries = (try? fm.contentsOfDirectory(atPath:folder.path)) ?? []
        for version in entries.sorted(by:{ $0.compare($1,options:.numeric) == .orderedDescending }) {
            guard version.range(of:"^[0-9]+[.][0-9]+[.][0-9]+$",options:.regularExpression) != nil else { continue }
            let path = folder.appendingPathComponent(version + "/bin/php").path
            if fm.isExecutableFile(atPath:path) && !result.contains(path) { result.append(path) }
        }
        let files = (try? fm.contentsOfDirectory(atPath:"/opt/local/bin")) ?? []
        for name in files.sorted().reversed() {
            guard name.range(of:"^php[0-9]{2,3}$",options:.regularExpression) != nil else { continue }
            let path = "/opt/local/bin/" + name
            if fm.isExecutableFile(atPath:path) && !result.contains(path) { result.append(path) }
        }
        return result
    }
    private func phpLabel(_ path:String) -> String {
        if path.hasPrefix(local("Runtimes/php").path + "/") {
            let version = URL(fileURLWithPath:path).deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            return "PHP " + version
        }
        return URL(fileURLWithPath:path).lastPathComponent
    }
    func configuration(_ s:Site) -> some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("Versión de PHP")
                Spacer()
                Menu(phpLabel(s.php)) {
                    ForEach(phpExecutables,id:\.self) { path in
                        Button(phpLabel(path)) { change(s,path) }
                    }
                    Button("Elegir ejecutable…") { if let path = choose(false) { change(s,path) } }
                }.fixedSize().disabled(model.running.contains(s.port) || model.running.contains(s.worker)).help(s.php)
            }
            Divider()
            HStack { Text("Node.js global"); Spacer(); Button(node) { page = 6 }.buttonStyle(.link).lineLimit(1).truncationMode(.middle) }
            Divider()
            HStack { Text("Carpeta"); Spacer(); Button(s.root) { NSWorkspace.shared.open(URL(fileURLWithPath:s.root)) }.buttonStyle(.link).lineLimit(1).truncationMode(.middle).help(s.root) }
            Divider()
            HStack { Text("URL local"); Spacer(); Link(s.url,destination:URL(string:s.url)!) }
        }.panel()
    }
    func information(_ s:Site) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Entorno del proyecto").font(.headline)
            Text(s.root).textSelection(.enabled)
            Text("PHP  ·  " + s.php).textSelection(.enabled)
            Divider()
            ForEach(["artisan","vendor/autoload.php","public/index.php",".env","package.json"],id:\.self) { file in
                let ok = fm.fileExists(atPath:s.root + "/" + file)
                Label(file,systemImage:ok ? "checkmark.circle.fill" : "minus.circle").foregroundColor(ok ? .primary : .secondary)
            }
            Divider()
            Text("Dominio propuesto").font(.caption).foregroundColor(.secondary)
            Text(s.secure).textSelection(.enabled)
            Button("Gestionar HTTPS") { page = 7 }
        }.panel()
    }
    func utilities(_ s:Site) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Button(model.running.contains(s.worker) ? "Detener cola" : "Iniciar cola") { model.toggle(s,true) }
            Divider()
            Button("Abrir en VS Code") { tools.start("open","/usr/bin/open",["-a","Visual Studio Code",s.root]) }
            Button("Abrir Terminal") { tools.start("open","/usr/bin/open",["-a","Terminal",s.root]) }
            Button("Registros de Laravel") { NSWorkspace.shared.open(URL(fileURLWithPath:s.root + "/storage/logs")) }
        }.panel()
    }
}
