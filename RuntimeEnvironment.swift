import Foundation
import SwiftUI
import Darwin

enum RuntimeKind: String, Codable { case php, node, composer
    var title: String { self == .node ? "Node.js" : rawValue.capitalized }
}
enum RuntimeOrigin: String {
    case lynko, macPorts, manual, system, external, incompatible, damaged
    var label: String {
        switch self {
        case .lynko: return "Lynko"; case .macPorts: return "MacPorts"
        case .manual: return "Manual"; case .system: return "Sistema"
        case .external: return "Externo"; case .incompatible: return "Incompatible"
        case .damaged: return "Dañado"
        }
    }
}
enum RuntimeHealth: String { case healthy, incompatible, damaged }
struct RuntimeRecord: Identifiable {
    var id: String { kind.rawValue + "|" + path }
    let kind: RuntimeKind; let version: String; let architecture: String
    let path: String; let origin: RuntimeOrigin; let health: RuntimeHealth
    let iniPath: String?; let extensions: [String]
}
enum RuntimeProbe {
    static let managedRoot = dataDir.appendingPathComponent("Runtimes", isDirectory: true)
    private static func run(_ path: String, _ args: [String]) -> (Int32,String) {
        guard fm.isExecutableFile(atPath:path) else { return (-1,"") }
        let p=Process(), pipe=Pipe(); p.executableURL=URL(fileURLWithPath:path); p.arguments=args
        p.standardOutput=pipe; p.standardError=pipe; p.standardInput=FileHandle.nullDevice
        var env=ProcessInfo.processInfo.environment; env["PATH"]=toolPath; p.environment=env
        do {
            try p.run()
            let until=ProcessInfo.processInfo.systemUptime+4
            while p.isRunning && ProcessInfo.processInfo.systemUptime < until { Thread.sleep(forTimeInterval:0.025) }
            if p.isRunning { p.terminate(); p.waitUntilExit(); return (-2,"") }
            return (p.terminationStatus,String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self))
        } catch { return (-1,error.localizedDescription) }
    }
    private static func paths(_ name:String)->[String] {
        let roots=["/opt/local/bin","/usr/local/bin","/opt/homebrew/bin","/usr/bin","/bin"] +
            (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator:":").map(String.init)
        var candidates=roots.map { URL(fileURLWithPath:$0).appendingPathComponent(name).path }
        if name == "php" {
            for root in roots {
                if let entries=try? fm.contentsOfDirectory(atPath:root) {
                    candidates += entries.filter { $0.range(of:"^php[0-9]{2,3}$",options:.regularExpression) != nil }
                        .map { URL(fileURLWithPath:root).appendingPathComponent($0).path }
                }
            }
        }
        let managedKind=managedRoot.appendingPathComponent(name == "composer" ? "composer" : name)
        if name == "composer" {
            candidates.append(managedRoot.appendingPathComponent("composer.phar").path)
        } else if let versions=try? fm.contentsOfDirectory(atPath:managedKind.path) {
            for version in versions {
                candidates.append(managedKind.appendingPathComponent(version).appendingPathComponent("bin").appendingPathComponent(name).path)
            }
        }
        var seen=Set<String>()
        return candidates.filter { fm.isExecutableFile(atPath:$0) && seen.insert($0).inserted }
    }
    private static func origin(_ p:String)->RuntimeOrigin {
        if p.hasPrefix(managedRoot.path+"/") { return .lynko }
        if p.hasPrefix("/opt/local/") { return .macPorts }
        if p.hasPrefix("/usr/bin/") || p.hasPrefix("/bin/") { return .system }
        if p.hasPrefix("/usr/local/") || p.hasPrefix("/opt/homebrew/") { return .manual }
        return .external
    }
    static func inspect(_ kind:RuntimeKind,_ path:String)->RuntimeRecord {
        let p=URL(fileURLWithPath:path).standardizedFileURL.path
        let result=run(p,kind == .php ? ["-v"] : ["--version"])
        let first=result.1.components(separatedBy:.newlines).first ?? ""
        let version=first.range(of:"[0-9]+(?:\\.[0-9]+)*",options:.regularExpression).map{String(first[$0])} ?? "desconocida"
        let file=run("/usr/bin/file",["-b",p]).1.lowercased()
        let arch=file.contains("arm64") && file.contains("x86_64") ? "universal" : (file.contains("arm64") ? "arm64" : (file.contains("x86_64") ? "x86_64" : "desconocida"))
        let compatible=arch == "universal" || (arch == "x86_64" && runtimeArch == "x64") || (arch == "arm64" && runtimeArch == "arm64")
        var ini:String?; var modules=[String]()
        if kind == .php && result.0 == 0 {
            let config=run(p,["--ini"]).1
            ini=config.components(separatedBy:.newlines).first(where:{$0.contains("Loaded Configuration File:")})?.components(separatedBy:":").dropFirst().joined(separator:":").trimmingCharacters(in:.whitespaces)
            modules=run(p,["-m"]).1.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespaces).lowercased()}.filter{ !$0.isEmpty && !$0.hasPrefix("[") }.sorted()
        }
        let health:RuntimeHealth = result.0 != 0 ? .damaged : (!compatible ? .incompatible : .healthy)
        let source:RuntimeOrigin = health == .damaged ? .damaged : (health == .incompatible ? .incompatible : origin(p))
        return RuntimeRecord(kind:kind,version:version,architecture:arch,path:p,origin:source,health:health,iniPath:ini,extensions:modules)
    }
    static func scan(_ kind:RuntimeKind)->[RuntimeRecord] {
        let names=kind == .php ? ["php"] : (kind == .node ? ["node"] : ["composer"])
        return names.flatMap(paths).map{inspect(kind,$0)}.sorted{$0.version.compare($1.version,options:.numeric) == .orderedDescending}
    }
}
struct ProjectRuntimeProfile: Codable {
    var phpPath:String?; var nodePath:String?; var composerPath:String?
    var publicDirectory:String?; var domain:String?; var queueEnabled=false
    var schedulerEnabled=false; var debugEnabled=false
    static func key(_ root:String)->String { "runtime.profile."+root }
    static func load(_ root:String)->ProjectRuntimeProfile {
        guard let d=UserDefaults.standard.data(forKey:key(root)),let p=try? JSONDecoder().decode(Self.self,from:d) else { return Self() }
        return p
    }
    func save(_ root:String)throws { UserDefaults.standard.set(try JSONEncoder().encode(self),forKey:Self.key(root)) }
}
struct RuntimeWorkbench: View {
    let kind:RuntimeKind; @ObservedObject var model:Model
    @State private var records=[RuntimeRecord](); @State private var project=""
    @State private var selection=""; @State private var notice=""; @State private var composerRecords=[RuntimeRecord](); @State private var composerPath=""; @State private var requirements=""
    private var site:Site? { model.sites.first{$0.id == project} }
    var body:some View {
        VStack(alignment:.leading,spacing:DS.Space.m) {
            HStack { VStack(alignment:.leading,spacing:3) {
                Text("Entornos "+kind.title).font(DS.TypeStyle.section)
                Text("Detección real · Las instalaciones externas son de solo lectura").font(DS.TypeStyle.meta).foregroundColor(.secondary)
            }; Spacer(); Button("Actualizar") { refresh() } }
            if !model.sites.isEmpty {
                Picker("Proyecto",selection:$project) { ForEach(model.sites){Text($0.name).tag($0.id)} }.frame(maxWidth:330)
                Picker("Runtime del proyecto",selection:$selection) {
                    Text("Usar configuración actual").tag("")
                    ForEach(records.filter{$0.health == .healthy}){Text("\($0.version) · \($0.origin.label)").tag($0.path)}
                }.onChange(of:selection){save($0)}
            }
            if !requirements.isEmpty { Text(requirements).font(DS.TypeStyle.meta).foregroundColor(.secondary).textSelection(.enabled) }
            if kind == .php && !composerRecords.isEmpty {
                Text("Composer").font(DS.TypeStyle.section)
                Picker("Ejecutable",selection:$composerPath) {
                    ForEach(composerRecords) { item in Text("\(item.version) · \(item.origin.label)").tag(item.path) }
                }
                HStack {
                    Button("Validar composer.json") { composerAction(["validate","--no-interaction"]) }
                    Button("Auditar seguridad") { composerAction(["audit","--no-interaction"]) }
                    Button("Dependencias desactualizadas") { composerAction(["outdated","--direct","--no-interaction"]) }
                }
                HStack {
                    Button("composer install") {
                        guard confirm("Instalar dependencias", "Composer puede ejecutar scripts y plugins declarados por el proyecto. Revisa composer.json y composer.lock antes de continuar.") else { return }
                        composerAction(["install","--no-interaction"])
                    }
                    Button("composer update") {
                        guard confirm("Actualizar dependencias", "Esta operación puede modificar composer.lock y actualizar paquetes. Solo se ejecuta por esta solicitud explícita.") else { return }
                        composerAction(["update","--no-interaction"])
                    }
                    Button("Cancelar") { Tools.shared.stop("composer") }.disabled(!Tools.shared.active("composer"))
                }
            }
            if records.isEmpty { Text("No se detectaron runtimes ejecutables. No se requiere Homebrew.").foregroundColor(.secondary) }
            ForEach(records){r in VStack(alignment:.leading,spacing:4){
                HStack { Text("\(r.kind.title) \(r.version)").bold(); Spacer(); Text(r.origin.label).font(DS.TypeStyle.meta); Image(systemName:r.health == .healthy ? "checkmark.circle.fill":"exclamationmark.triangle.fill").foregroundColor(r.health == .healthy ? .green:.orange) }
                Text(r.path).font(DS.TypeStyle.meta).textSelection(.enabled)
                Text("Arquitectura: \(r.architecture) · Estado: \(r.health.rawValue)").font(DS.TypeStyle.meta).foregroundColor(.secondary)
                if let ini=r.iniPath { Text("php.ini: "+ini).font(DS.TypeStyle.meta).textSelection(.enabled) }
                if r.kind == .php { Text("Extensiones activas: "+(r.extensions.isEmpty ? "ninguna":r.extensions.joined(separator:", "))).font(DS.TypeStyle.meta).foregroundColor(.secondary).textSelection(.enabled) }
            }.padding(DS.Space.m).background(DS.inset).cornerRadius(DS.Radius.s)}
            if !notice.isEmpty { Text(notice).font(DS.TypeStyle.meta).foregroundColor(.secondary) }
            Text("Lynko no repara, actualiza ni elimina MacPorts, runtimes manuales o del sistema.").font(DS.TypeStyle.meta).foregroundColor(.secondary)
        }.panel().onAppear { project=model.sites.first?.id ?? ""; refresh() }
        .onChange(of:project){_ in loadSelection()}
    }
    private func refresh(){ DispatchQueue.global(qos:.utility).async { let found=RuntimeProbe.scan(kind); let composer=kind == .php ? RuntimeProbe.scan(.composer):[]; DispatchQueue.main.async { records=found; composerRecords=composer; if composerPath.isEmpty { composerPath=composer.first?.path ?? "" }; loadSelection() } } }
    private func loadSelection(){
        guard let s=site else {selection="";requirements="";return}
        let p=ProjectRuntimeProfile.load(s.root)
        selection=kind == .php ? (p.phpPath ?? ""):(p.nodePath ?? "")
        var lines=[String]()
        if let manifest=try? LynkoManifest.load(projectRoot:URL(fileURLWithPath:s.root)) {
            lines.append("lynko.json · schema 1 · PHP: " + (manifest.runtime?.php ?? "sin requisito") + " · Node: " + (manifest.runtime?.node ?? "sin requisito"))
        } else if fm.fileExists(atPath:s.root+"/lynko.json") { lines.append("lynko.json inválido o incompatible; revisa el archivo.") }
        if kind == .node {
            for name in [".nvmrc",".node-version"] {
                let url=URL(fileURLWithPath:s.root).appendingPathComponent(name)
                if let value=try? String(contentsOf:url,encoding:.utf8) { lines.append(name + ": " + value.trimmingCharacters(in:.whitespacesAndNewlines)) }
            }
            let package=URL(fileURLWithPath:s.root).appendingPathComponent("package.json")
            if let data=try? Data(contentsOf:package), let object=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
               let engines=object["engines"] as? [String:Any], let node=engines["node"] { lines.append("package.json · engines.node: " + String(describing:node)) }
        }
        requirements=lines.joined(separator:"\n")
    }
    private func composerAction(_ arguments:[String]) {
        guard let s=site, !composerPath.isEmpty else { notice="Selecciona un proyecto y un Composer detectado."; return }
        let profile=ProjectRuntimeProfile.load(s.root)
        let php=profile.phpPath ?? (s.php.hasPrefix("/") ? s.php : (records.first(where:{$0.health == .healthy})?.path ?? ""))
        guard fm.isExecutableFile(atPath:php) else { notice="El PHP configurado para este proyecto no es ejecutable."; return }
        Tools.shared.start("composer",php,[composerPath]+arguments,s.root)
        notice="Composer inició la operación. Consulta Registros para ver la salida."
    }
    private func save(_ value:String){ guard let s=site else{return}; var p=ProjectRuntimeProfile.load(s.root); if kind == .php {p.phpPath=value.isEmpty ? nil:value} else {p.nodePath=value.isEmpty ? nil:value}; do {try p.save(s.root);notice="Perfil guardado para "+s.name} catch {notice=error.localizedDescription} }
}
