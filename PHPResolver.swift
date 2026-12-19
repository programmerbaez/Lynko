import Foundation

struct PHPResolution:Decodable {
    let path:String
    let message:String
}

enum PHPResolver {
    static let inherited = ProcessInfo.processInfo.environment["PATH"] ?? ""

    private static func run(_ mode:String,_ site:String,_ preferred:String,_ folder:String) throws -> Data {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath:"/usr/bin/perl")
        task.arguments = [resources.appendingPathComponent("resolve-php.pl").path,mode,site,preferred,folder]
        var env = ProcessInfo.processInfo.environment
        env["FARO_INHERITED_PATH"] = inherited
        task.environment = env
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
        return data
    }

    static func list(_ preferred:String,completion:@escaping ([String])->Void) {
        DispatchQueue.global(qos:.utility).async {
            do {
                let data = try run("list","php",preferred,"")
                let paths = try JSONDecoder().decode([String].self,from:data)
                DispatchQueue.main.async { completion(paths) }
            } catch { DispatchQueue.main.async { completion([]) } }
        }
    }

    static func resolve(_ site:String,_ folder:String,completion:@escaping (PHPResolution)->Void) {
        let preferred = UserDefaults.standard.string(forKey:"php") ?? "php"
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let data = try run("resolve",site,preferred,folder)
                let result = try JSONDecoder().decode(PHPResolution.self,from:data)
                DispatchQueue.main.async { completion(result) }
            } catch {
                let result = PHPResolution(path:"",message:"No se pudo comprobar PHP. " + error.localizedDescription)
                DispatchQueue.main.async { completion(result) }
            }
        }
    }
}

extension Model {
    func startPHP(_ site:Site,queue:Bool) {
        let port = queue ? site.worker : site.port
        guard !starting.contains(port) else { return }
        error = ""
        starting.insert(port)
        PHPResolver.resolve(site.php,site.root) { [weak self] result in
            guard let owner = self, owner.starting.remove(port) != nil else { return }
            guard let current = owner.sites.first(where:{ $0.id == site.id }),
                  current.port == site.port, current.php == site.php else { return }
            guard !result.path.isEmpty else { owner.error = result.message; return }
            let flags:Int32 = current.mode + (queue ? 1 : 0)
            let reply = run_job(current.root,result.path,current.log,port,flags,resources.path)
            owner.error = message(reply)
            if owner.error.isEmpty { owner.phpPaths[port] = result.path }
            owner.refresh()
        }
    }

    func artisan(_ site:Site,_ command:String) {
        PHPResolver.resolve(site.php,site.root) { [weak self] result in
            guard let owner = self else { return }
            guard !result.path.isEmpty else { owner.error = result.message; return }
            owner.error = ""
            Tools.shared.start("artisan",result.path,["artisan",command],site.root)
        }
    }
}
