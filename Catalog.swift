import SwiftUI
import AppKit
import Darwin
import Darwin

#if arch(arm64)
let runtimeArch = "arm64"
#else
let runtimeArch = "x64"
#endif
let runtimeOS:String = {
    let v = ProcessInfo.processInfo.operatingSystemVersion
    return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
}()

struct Release:Decodable,Identifiable {
    let version:String
    let method:String
    let reason:String
    let path:String
    var id:String { version }
    var usable:Bool { !path.isEmpty }
}
struct Branch:Decodable,Identifiable {
    let branch:String
    let items:[Release]
    var id:String { branch }
    var installed:[Release] { items.filter { $0.usable } }
}
struct Listing:Decodable {
    let rows:[Branch]
    let warning:String
}
final class Catalog:ObservableObject {
    private var rows:[Branch] = []
    @Published private(set) var visible:[Branch] = []
    private var query = ""
    private var onlyAvailable = true
    private var lastFetch = Date.distantPast
    private var pending = false
    func filterRows(_ text:String, _ only:Bool) {
        query = text
        onlyAvailable = only
        visible = rows.compactMap { row in
            let matches = row.items.filter { item in
                (text.isEmpty || item.version.hasPrefix(text)) && (!only || item.usable || !item.method.isEmpty)
            }
            return matches.isEmpty ? nil : Branch(branch:row.branch,items:matches)
        }
    }
    @Published var note = ""
    @Published var loading = false
    private let processLock = NSLock()
    private var activeProcess:Process?
    private var cancellationRequested = false
    private func isCancelled() -> Bool {
        processLock.lock()
        defer { processLock.unlock() }
        return cancellationRequested
    }
    func cancel() {
        processLock.lock()
        cancellationRequested = true
        let process = activeProcess
        processLock.unlock()
        process?.terminate()
    }
    private func read(_ name:String,_ mode:String,_ selected:String) throws -> Listing {
        if isCancelled() { throw CancellationError() }
        let task = Process()
        let file = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to:file,options:.withoutOverwriting)
        defer { try? fm.removeItem(at:file) }
        let output = try FileHandle(forWritingTo:file)
        defer { try? output.close() }
        task.executableURL = URL(fileURLWithPath:"/usr/bin/perl")
        task.arguments = [resources.appendingPathComponent("catalog.pl").path,name,mode,runtimeArch,runtimeOS,selected]
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        processLock.lock()
        if cancellationRequested {
            processLock.unlock()
            throw CancellationError()
        }
        activeProcess = task
        processLock.unlock()
        defer {
            processLock.lock()
            if activeProcess === task { activeProcess = nil }
            processLock.unlock()
        }
        try task.run()
        let deadline = ProcessInfo.processInfo.systemUptime + (mode == "preview" ? 7.0 : 26.0)
        while task.isRunning {
            if isCancelled() || ProcessInfo.processInfo.systemUptime >= deadline {
                task.terminate()
                let grace = ProcessInfo.processInfo.systemUptime + 0.5
                while task.isRunning && ProcessInfo.processInfo.systemUptime < grace {
                    Thread.sleep(forTimeInterval:0.025)
                }
                if task.isRunning { _ = Darwin.kill(task.processIdentifier,SIGKILL) }
                task.waitUntilExit()
                if isCancelled() { throw CancellationError() }
                throw URLError(.timedOut)
            }
            Thread.sleep(forTimeInterval:0.05)
        }
        if isCancelled() { throw CancellationError() }
        try output.close()
        guard task.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        return try JSONDecoder().decode(Listing.self,from:Data(contentsOf:file))
    }
    private func display(_ listing:Listing) {
        rows = listing.rows
        filterRows(query,onlyAvailable)
        note = listing.warning
    }
    func fetch(_ name:String,_ mode:String,_ selected:String) {
        if loading { if mode == "local" { pending = true }; return }
        if mode == "auto" && Date().timeIntervalSince(lastFetch) < 60 { return }
        let preview = rows.isEmpty && mode != "local"
        processLock.lock()
        cancellationRequested = false
        processLock.unlock()
        loading = true
        note = ""
        DispatchQueue.global(qos:.utility).async {
            if preview, let cached = try? self.read(name,"preview",selected) {
                DispatchQueue.main.async { self.display(cached) }
            }
            let result = Result { try self.read(name,mode,selected) }
            DispatchQueue.main.async {
                switch result {
                case .success(let listing):
                    self.display(listing)
                    if mode != "local" && listing.warning.isEmpty { self.lastFetch = Date() }
                case .failure(let error):
                    if error is CancellationError {
                        self.note = "Consulta cancelada. Puedes volver a actualizar el catálogo."
                    } else {
                        self.note = "No se pudo actualizar el catálogo. " + error.localizedDescription + " Pulsa Actualizar catálogo para reintentar."
                    }
                }
                self.loading = false
                if self.pending { self.pending = false; self.fetch(name,"local",selected) }
            }
        }
    }
}

struct RuntimeTable:View {
    let kind:String
    @Binding var selection:String
    @ObservedObject var tools:Tools
    @StateObject private var catalog = Catalog()
    @State private var filter = ""
    @State private var availableOnly = true
    private var title:String { kind == "php" ? "PHP" : "Node.js" }
    private var busy:Bool { tools.active("admin") || tools.active("runtime") }
    @State private var batch = 0
    private let limit = 8
    private var lastBatch:Int { max(0,(catalog.visible.count - 1) / limit) }
    private var displayed:[Branch] { Array(catalog.visible.dropFirst(min(batch,lastBatch)*limit).prefix(limit)) }
    private func applyFilter() {
        batch = 0
        catalog.filterRows(filter,availableOnly)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            header
            controls
            if !catalog.note.isEmpty { Text(catalog.note).font(DS.TypeStyle.meta).foregroundColor(.orange) }
            if catalog.loading { ProgressView("Actualizando versiones de " + title + "…").controlSize(.small) }
            if busy { Text("Operación en curso. Consulta la salida antes de cerrar Lynko.").foregroundColor(.secondary) }
            table
            footer
        }.panel()
        .onAppear { catalog.fetch(kind,"auto",selection) }
        .onChange(of:filter) { _ in applyFilter() }
        .onChange(of:availableOnly) { _ in applyFilter() }
        .onChange(of:busy) { working in
            if !working { catalog.fetch(kind,"local",selection) }
        }
    }
    private var header:some View {
        HStack {
            VStack(alignment:.leading,spacing:DS.Space.xs) {
                Text("Versiones de " + title).font(DS.TypeStyle.section)
                Text("macOS " + runtimeOS + "  ·  " + runtimeArch).foregroundColor(.secondary)
            }
            Spacer()
            if catalog.loading {
                Button("Cancelar") { catalog.cancel() }.disabled(busy)
            } else {
                Button("Actualizar catálogo") { catalog.fetch(kind,"online",selection) }.disabled(busy)
            }
        }
    }
    private var controls:some View {
        HStack {
            TextField("Buscar por versión",text:$filter).frame(width:160)
            Spacer()
            Toggle("Solo con opción de instalación o uso",isOn:$availableOnly)
        }
    }
    private var table:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text("Rama").frame(width:52,alignment:.leading)
                Text("Versión").frame(width:118,alignment:.leading)
                Text("Instalación local")
                Spacer()
                Text("Acciones")
            }.font(DS.TypeStyle.meta.bold()).foregroundColor(.secondary).padding(9)
            Divider()
            if catalog.visible.isEmpty && !catalog.loading { Text("Sin resultados. Revisa el filtro o actualiza el catálogo.").padding(DS.Space.m) }
            ForEach(displayed) { branch in
                ReleaseLine(kind:kind,row:branch,selection:$selection,tools:tools)
                    .disabled(busy)
                Divider()
            }
            if lastBatch > 0 { paging }
        }.overlay(RoundedRectangle(cornerRadius:DS.Radius.s).strokeBorder(DS.hairline))
    }
    private var paging:some View {
        HStack {
            Text("\(catalog.visible.count) ramas").foregroundColor(.secondary)
            Spacer()
            Button("Anterior") { batch = max(0,min(batch,lastBatch)-1) }.disabled(batch == 0)
            Text("\(min(batch,lastBatch)+1) / \(lastBatch+1)").monospacedDigit()
            Button("Siguiente") { batch += 1 }.disabled(batch >= lastBatch)
        }.padding(DS.Space.s)
    }
    @ViewBuilder private var footer:some View {
        if kind == "php" {
            Text("MacPorts ofrece un paquete por rama. Compilar genera un PHP CLI privado y puede tardar varios minutos.").font(DS.TypeStyle.meta).foregroundColor(.secondary)
            HStack {
                Button("Dependencias para compilar") { tools.install("pkgconfig libxml2 openssl sqlite3 oniguruma6 curl libzip zlib") }
                Button("Sincronizar MacPorts") { tools.admin("/opt/local/bin/port -N sync","Actualizar el índice de MacPorts") }
                Button("Verificar PHP") { tools.script("diagnostico","diagnostics.sh",[selection]) }
            }.disabled(busy)
        } else {
            Text("Elige la versión exacta en cada fila. Las descargas se guardan por separado y se comprueban con npm.").font(DS.TypeStyle.meta).foregroundColor(.secondary)
            TextField("Ruta de Node.js",text:$selection)
            HStack {
                Button("Elegir Node…") {
                    if let path = choose(false) { selection = path; catalog.fetch(kind,"local",path) }
                }
                Button("Verificar npm") { tools.script("version","node.sh",[selection,"version"]) }
                Button("Node 22 vía MacPorts") { tools.install("nodejs22 npm10") }.disabled(busy)
            }
        }
    }
}

struct ReleaseLine:View {
    let kind:String
    let row:Branch
    @Binding var selection:String
    @ObservedObject var tools:Tools
    @State private var preferred = ""
    private var selected:Release {
        if let item = row.items.first(where:{ $0.version == preferred }) { return item }
        return row.items[0]
    }
    private var current:Release? {
        row.installed.first(where:{ $0.path == selection }) ?? row.installed.first
    }
    private var actionTitle:String {
        if selected.method == "source" { return "Compilar" }
        if let old = current, selected.version.compare(old.version,options:.numeric) == .orderedDescending { return "Actualizar" }
        return "Instalar"
    }
    private var portKey:String { "php" + row.branch.replacingOccurrences(of:".",with:"") }
    private func install() {
        let value = selected
        guard value.version.range(of:"^[0-9]+[.][0-9]+[.][0-9]+$",options:.regularExpression) != nil else { return }
        if value.method == "port" {
            let key = portKey
            guard key.range(of:"^php[0-9]{2,3}$",options:.regularExpression) != nil else { return }
            let packages = ["", "-sqlite","-mysql","-postgresql","-curl","-mbstring","-zip","-openssl"].map { key + $0 }
            if fm.fileExists(atPath:"/opt/local/bin/" + key) {
                tools.admin("/opt/local/bin/port -N upgrade " + key,"Actualizar la instalación compartida de MacPorts")
            } else { tools.install(packages.joined(separator:" ")) }
            return
        }
        let message = kind == "php" ? "Se descargará el código oficial y se compilará con las dependencias de MacPorts. La compilación puede fallar si la versión requiere bibliotecas antiguas." : "Se descargará el binario oficial de Node.js y se probará junto con npm."
        guard confirm(actionTitle + " " + kind + " " + value.version,message + " Las versiones antiguas pueden estar fuera de soporte. Usa solo las que necesites.") else { return }
        tools.script("runtime","runtime.sh",[kind,value.version,runtimeArch])
    }
    var body:some View {
        HStack {
            Text(row.branch).fontWeight(.medium).frame(width:52,alignment:.leading)
            versionsMenu
            localInfo
            Spacer()
            actions
        }.padding(.horizontal,9).frame(height:49)
        .background(current == nil ? DS.inset : DS.hover)
    }
    @State private var choosing = false
    private var versionsMenu:some View {
        Button { choosing = true } label: {
            HStack { Text(selected.version); Spacer(); Image(systemName:"chevron.down") }
        }.frame(width:118).popover(isPresented:$choosing) {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:DS.Space.xs) {
                    ForEach(row.items) { item in
                        Button {
                            preferred = item.version
                            choosing = false
                        } label: {
                            HStack {
                                Text(item.version)
                                Spacer()
                                if item.usable { Image(systemName:"checkmark.circle.fill").foregroundColor(.green) }
                            }.padding(6).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(DS.Space.s)
            }.frame(width:180,height:min(310,CGFloat(row.items.count)*34+20))
        }
    }
    private var localInfo:some View {
        VStack(alignment:.leading,spacing:3) {
            if let installed = current {
                Text(installed.version + (selection == installed.path ? " · En uso" : " · Local")).foregroundColor(.green).help(installed.path)
            } else { Text("Sin instalar").foregroundColor(.secondary) }
            if !selected.usable && !selected.reason.isEmpty { Text(selected.reason).foregroundColor(.secondary) }
        }.font(DS.TypeStyle.meta).lineLimit(1)
    }
    @ViewBuilder private var actions:some View {
        if selected.usable {
            if kind == "php" && selected.path == "/opt/local/bin/" + portKey {
                Button("+ Xdebug") { tools.install(portKey + "-xdebug") }.controlSize(.small)
            }
            Button("Usar") { selection = selected.path }.disabled(selection == selected.path)
        } else if !selected.method.isEmpty {
            Button(actionTitle,action:install)
        } else { Image(systemName:"minus.circle").foregroundColor(.secondary) }
    }
}
