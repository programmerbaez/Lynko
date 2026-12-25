import SwiftUI
import AppKit

struct ExtraPanels: View {
    @ObservedObject var tools:Tools
    @ObservedObject var model:Model
    @Binding var php:String
    let page:Int
    @AppStorage("nodePath") var node = "/opt/local/bin/node"
    @State private var showOutput = false
    @State var line = "1"
    @State var source = ""
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            switch page {
            case 2: runtimes
            case 3: databases
            case 6: javascript
            case 7: domains
            case 8: tunnels
            case 9: captures
            case 10: debugging
            case 11: integrations
            case 12: shortcuts
            default: EmptyView()
            }
            if !tools.selectedLog.isEmpty {
                Divider()
                DisclosureGroup("Salida de " + tools.selectedLog,isExpanded:$showOutput) {
                    if showOutput { ToolOutput(file:tools.log(tools.selectedLog)).id(tools.selectedLog) }
                    Button("Abrir registro") { NSWorkspace.shared.open(tools.log(tools.selectedLog)) }
                }
            }
        }
    }
    func output(_ text:String) -> some View {
        LogPanel(text:text)
    }
    var runtimes: some View {
        RuntimeTable(kind:"php",selection:$php,tools:tools).id("php")
    }
    var nodeTable: some View {
        RuntimeTable(kind:"node",selection:$node,tools:tools).id("node")
    }
    var databases:some View {
        ServiceHub(tools:tools,model:model)
    }
    func database(_ title:String,_ key:String,_ package:String,_ port:Int) -> some View {
        let serviceState = tools.state(key)
        return VStack(alignment:.leading,spacing:DS.Space.m) {
                Text("\(title)  ·  127.0.0.1:\(port)").font(DS.TypeStyle.section)
                HStack {
                    Label("Estado: " + serviceState,systemImage:serviceState == "healthy" ? "checkmark.circle" : "exclamationmark.circle")
                    if let process = tools.tasks[key] {
                        Text("PID " + String(process.processIdentifier))
                    }
                    if let started = tools.startedAt[key] {
                        Text("\(Int(Date().timeIntervalSince(started))) s")
                    }
                }.font(DS.TypeStyle.meta).foregroundColor(.secondary)
                if let failure = tools.lastErrors[key] { Text(failure).font(DS.TypeStyle.meta).foregroundColor(.orange) }
                HStack {
                    Button("Instalar") { tools.install(package) }.disabled(tools.active(key))
                    Button(tools.active(key) ? "Detener" : "Iniciar") {
                        if tools.active(key) { tools.stop(key) } else { tools.script(key,"service.sh",[key]) }
                    }
                    Button("Reiniciar") { tools.restart(key) }.disabled(!tools.active(key))
                    Button("Copiar .env") {
                        if let text = try? String(contentsOf:local(key + "/laravel.env"),encoding:.utf8) {
                            copyText(text); tools.status = "Configuración con contraseña copiada al portapapeles"
                        } else { tools.status = "Inicia el servicio y consulta el registro" }
                    }
                    Button("Registro") { tools.selectedLog = key }
                }
            }.panel()
    }
    var javascript:some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            nodeTable
            VStack(alignment:.leading,spacing:DS.Space.m) {
            Text("Scripts por proyecto").font(DS.TypeStyle.section)
            if model.sites.isEmpty { Text("Agrega un sitio para ejecutar sus scripts.").foregroundColor(.secondary) }
            Text("Usa una carpeta con node y npm. Los scripts del proyecto se ejecutan con tus permisos.")
            ForEach(model.sites) { s in
                let key = "node-\(s.port)"
                Text(s.name).font(DS.TypeStyle.section)
                if let process = tools.tasks[key] {
                    HStack {
                        Label("PID " + String(process.processIdentifier) + " · " + tools.state(key),systemImage:"terminal")
                        if let started = tools.startedAt[key] { Text(String(Int(Date().timeIntervalSince(started))) + " s") }
                    }.font(DS.TypeStyle.meta).foregroundColor(.secondary)
                }
                if let failure = tools.lastErrors[key] { Text(failure).font(DS.TypeStyle.meta).foregroundColor(.orange) }
                HStack {
                    ForEach(["install","dev","build"],id:\.self) { task in
                        Button(task == "install" ? "npm install" : "npm run " + task) {
                            tools.script(key,"node.sh",[node,task],s.root)
                        }.disabled(tools.active(key))
                    }
                    Button("Detener") { tools.stop(key) }.disabled(!tools.active(key))
                    Button("Reiniciar") { tools.restart(key) }.disabled(!tools.active(key))
                    Button("Salida") { tools.selectedLog = key }
                }
            }
            }.panel()
        }
    }
    var domains:some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            Text("HTTPS local con Caddy").font(DS.TypeStyle.section)
            Text("Agrega el dominio, inicia PHP y HTTPS, y autoriza la raíz local si quieres que el navegador confíe en ella. Reinicia HTTPS si cambia la lista de sitios.")
            if let process = tools.tasks["https"] {
                Label("PID " + String(process.processIdentifier) + " · " + tools.state("https"),systemImage:"network")
                    .font(DS.TypeStyle.meta).foregroundColor(.secondary)
            }
            if let failure = tools.lastErrors["https"] { Text(failure).font(DS.TypeStyle.meta).foregroundColor(.orange) }
            HStack {
                Button("Instalar Caddy") { tools.install("caddy") }
                Button(tools.active("https") ? "Detener HTTPS" : "Iniciar HTTPS") {
                    if tools.active("https") { tools.stop("https") } else { tools.proxy(model.sites) }
                }
                Button("Reiniciar HTTPS") { tools.restart("https") }.disabled(!tools.active("https"))
                Button("Confiar en la raíz…") { tools.trust() }
            }
            ForEach(model.sites) { s in
                Divider()
                Text(s.secure).textSelection(.enabled)
                HStack {
                    Button("Agregar dominio…") { tools.hosts(s,true) }
                    Button("Retirar…") { tools.hosts(s,false) }
                    Button("Abrir HTTPS") { NSWorkspace.shared.open(URL(string:s.secure)!) }
                    Button("Abrir HTTP") { NSWorkspace.shared.open(URL(string:"http://\(s.host):\(s.port)")!) }
                }
            }
        }
    }
    var tunnels:some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            Button("Instalar cloudflared") { tools.install("cloudflared") }
            Text("Un túnel permite acceso público al sitio completo. Usa datos de prueba, autenticación y APP_DEBUG=false. No compartas herramientas de administración.")
            ForEach(model.sites) { s in
                let key = "tunnel-\(s.port)"
                HStack {
                    Text(s.name)
                    Button(tools.active(key) ? "Cerrar túnel" : "Publicar temporalmente…") {
                        if tools.active(key) { tools.stop(key) }
                        else if confirm("¿Publicar " + s.name + " en Internet?","El sitio estará accesible mediante Cloudflare sin protección adicional hasta que cierres el túnel.") {
                            tools.start(key,"/usr/bin/env",["cloudflared","tunnel","--no-autoupdate","--url",s.url])
                        }
                    }.disabled(!tools.active(key) && (!model.running.contains(s.port) || s.debugEnabled || s.dumpsEnabled))
                }
                if tools.active(key) {
                    let url = tools.tunnelURL(key)
                    Text(url.isEmpty ? "Solicitando URL…" : url).textSelection(.enabled)
                    if !url.isEmpty { Button("Copiar enlace") { copyText(url) } }
                }
            }
            Text("Para publicar, inicia el sitio con Dumps y Xdebug desactivados.")
        }
    }
    func flag(_ s:Site,_ debug:Bool) -> some View {
        let key = (debug ? "debug." : "dumps.") + s.root
        return Toggle(s.name,isOn:Binding(get:{ UserDefaults.standard.bool(forKey:key) },set:{ value in
            UserDefaults.standard.set(value,forKey:key); tools.refresh()
        })).disabled(model.running.contains(s.port) || model.running.contains(s.worker))
    }
    var captures:some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            Text("Detén PHP y la cola para cambiar la captura. Usa lynko_dump($valor) o dump() si el framework conserva el manejador de Symfony. Los datos se guardan localmente.")
            ForEach(model.sites) { s in
                let file = URL(fileURLWithPath:s.log + ".dump")
                flag(s,false)
                output(tailText(file))
                HStack {
                    Button("Copiar ejemplo") { copyText("lynko_dump(['estado' => 'OK']);") }
                    Button("Limpiar vista") { try? Data().write(to:file,options:.atomic); tools.refresh() }
                }
            }
        }
    }
    var debugging:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Instala Xdebug desde PHP. Activa el sitio detenido, inicia PHP y escucha antes de abrir una petición. El navegador esperará mientras inspeccionas la sesión.")
            ForEach(model.sites) { s in
                HStack {
                    flag(s,true)
                    Button("Abrir con disparador") { NSWorkspace.shared.open(URL(string:s.url + "/?XDEBUG_TRIGGER=Lynko")!) }
                        .disabled(!tools.listening || !model.running.contains(s.port) || !s.debugEnabled)
                }
            }
            HStack {
                Button(tools.listening ? "Escuchando en 9003" : "Escuchar") { tools.debugger("listen") }.disabled(tools.listening)
                Button("Detener escucha") { tools.debugger("stop") }.disabled(!tools.listening)
                Button("Archivo PHP…") { if let file = choose(false) { source = file } }
                TextField("Línea",text:$line).frame(width:60)
                Button("Añadir punto") {
                    if let n = Int(line), n > 0, !source.isEmpty {
                        tools.debugger("breakpoint_set -t line -f " + URL(fileURLWithPath:source).absoluteString + " -n \(n)")
                    }
                }
            }
            Text(source).lineLimit(1)
            HStack {
                Button("Continuar") { tools.debugger("run") }
                Button("Entrar") { tools.debugger("step_into") }
                Button("Avanzar") { tools.debugger("step_over") }
                Button("Salir") { tools.debugger("step_out") }
            }
            HStack {
                Button("Pila") { tools.debugger("stack_get") }
                Button("Variables") { tools.debugger("context_get") }
                Button("Desconectar") { tools.debugger("detach") }
                Button("Limpiar") { tools.debugger("clear") }
            }
            output(message(debug_action("view")))
        }
    }
    var integrations:some View {
        VStack(alignment:.leading,spacing:DS.Space.s) {
            HStack(spacing:DS.Space.s) {
                Button { tools.script("diagnostico","diagnostics.sh",[php]) } label: {
                    Label("Diagnóstico",systemImage:"stethoscope")
                }.buttonStyle(LynkoButton(.primary))
                Button { NSWorkspace.shared.open(dataDir) } label: {
                    Label("Datos de Lynko",systemImage:"folder")
                }.buttonStyle(LynkoButton())
                Spacer(minLength:0)
                Text("\(model.sites.count) proyectos").font(DS.TypeStyle.meta).foregroundColor(.secondary)
            }
            if model.sites.isEmpty {
                Label("Agrega un proyecto Laravel para habilitar sus integraciones.",systemImage:"info.circle")
                    .font(DS.TypeStyle.meta).foregroundColor(.secondary).padding(.vertical,DS.Space.s)
            }
            ForEach(model.sites) { s in
                Divider()
                HStack(spacing:DS.Space.s) {
                    Image(systemName:"folder.fill").foregroundColor(DS.accent).frame(width:20)
                    VStack(alignment:.leading,spacing:2) {
                        Text(s.name).fontWeight(.medium).lineLimit(1)
                        Text(s.root).font(DS.TypeStyle.meta).foregroundColor(.secondary)
                            .lineLimit(1).truncationMode(.middle).help(s.root)
                    }
                    Spacer(minLength:DS.Space.s)
                    Menu {
                        Button("Visual Studio Code") { tools.start("open","/usr/bin/open",["-a","Visual Studio Code",s.root]) }
                        Button("Terminal") { tools.start("open","/usr/bin/open",["-a","Terminal",s.root]) }
                        Button("PhpStorm") { tools.start("open","/usr/bin/open",["-a","PhpStorm",s.root]) }
                    } label: {
                        Label("Abrir",systemImage:"arrow.up.right.square")
                    }.fixedSize()
                    Button { model.artisan(s,"route:list") } label: {
                        Image(systemName:"point.3.connected.trianglepath.dotted")
                    }.buttonStyle(LynkoButton(.icon)).help("Listar rutas de " + s.name)
                    Button { model.artisan(s,"config:clear") } label: {
                        Image(systemName:"arrow.clockwise")
                    }.buttonStyle(LynkoButton(.icon)).help("Limpiar configuración Laravel de " + s.name)
                }
                .padding(.vertical,DS.Space.xs)
            }
            Text("Las acciones se ejecutan por proyecto y utilizan los permisos del usuario.")
                .font(DS.TypeStyle.meta).foregroundColor(.secondary)
        }
    }
    var shortcuts:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Atajos dentro de Lynko").font(DS.TypeStyle.section)
            Text("⌘K   Paleta de comandos\n⌘,   Ajustes\n⌘N   Agregar sitio\n⌘1   General\n⌘2   Sitios\n⌘3   PHP\n⌘4   Servicios\n⌘5   Correo\n⌘6   Registros\n⌘7   Node\n⌘8   Dominios\n⌘9   Expose\n⇧⌘D   Depurador\n⇧⌘M   Dumps\n⇧⌘I   Integraciones").lineSpacing(8)
        }
    }
}

private struct ToolOutput:View {
    let file:URL
    @State private var value = ""
    @State private var reading = false
    private func load() {
        guard !reading else { return }
        reading = true
        DispatchQueue.global(qos:.utility).async {
            let text = tailText(file)
            DispatchQueue.main.async {
                if value != text { value = text }
                reading = false
            }
        }
    }
    var body:some View {
        LogPanel(text:value).onAppear { load() }
            .onReceive(Timer.publish(every:2,on:.main,in:.default).autoconnect()) { _ in load() }
    }
}

private struct LogPanel:View {
    let text:String
    var body:some View {
        VStack(spacing:DS.Space.s) {
            HStack {
                Label("Consola",systemImage:"terminal").font(DS.TypeStyle.meta.bold()).foregroundColor(.white)
                Spacer()
                Button("Copiar") { copyText(text) }.disabled(text.isEmpty)
            }
            LogText(value:text.isEmpty ? "Sin salida todavía" : text).frame(height:180)
        }.padding(DS.Space.l).background(Color(white:0.085)).cornerRadius(DS.Radius.m)
            .environment(\.colorScheme,.dark)
    }
}
private struct LogText:NSViewRepresentable {
    let value:String
    func makeNSView(context:Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let text = scroll.documentView as? NSTextView {
            text.drawsBackground = false
            text.isEditable = false
            text.isSelectable = true
            text.textContainer?.widthTracksTextView = true
        }
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        guard let text = scroll.documentView as? NSTextView, text.string != value else { return }
        let result = NSMutableAttributedString(string:"")
        let font = NSFont.monospacedSystemFont(ofSize:NSFont.smallSystemFontSize,weight:.regular)
        let lines = value.components(separatedBy:"\n")
        for (i,line) in lines.enumerated() {
            let lower = line.lowercased()
            let color:NSColor
            if ["error","fatal","exception","failed"].contains(where:{ lower.contains($0) }) {
                color = NSColor(srgbRed:1,green:0.56,blue:0.56,alpha:1)
            } else if lower.contains("warn") || lower.contains("aviso") || lower.contains("advertencia") {
                color = NSColor(srgbRed:1,green:0.78,blue:0.43,alpha:1)
            } else { color = NSColor(white:0.9,alpha:1) }
            result.append(NSAttributedString(string:(i == 0 ? "" : "\n") + line,attributes:[.font:font,.foregroundColor:color]))
        }
        text.textStorage?.setAttributedString(result)
        DispatchQueue.main.async { text.scrollToEndOfDocument(nil) }
    }
}
