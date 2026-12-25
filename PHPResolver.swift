import Foundation
import Darwin

let processLifecycleQueue = DispatchQueue(label:"dev.baez.lynko.process-lifecycle")

struct PHPResolution:Decodable {
    let path:String
    let message:String
    let version:String?
}

enum PHPResolver {
    private static let checks:OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()
    static let inherited = ProcessInfo.processInfo.environment["PATH"] ?? ""

    private static func run(_ mode:String,_ site:String,_ preferred:String,_ folder:String) throws -> Data {
        let task = Process()
        let outputURL = fm.temporaryDirectory.appendingPathComponent("lynko-php-\(UUID().uuidString).json")
        try Data().write(to:outputURL,options:.withoutOverwriting)
        defer { try? fm.removeItem(at:outputURL) }
        let output = try FileHandle(forWritingTo:outputURL)
        defer { try? output.close() }
        task.executableURL = URL(fileURLWithPath:"/usr/bin/perl")
        task.arguments = [resources.appendingPathComponent("resolve-php.pl").path,mode,site,preferred,folder]
        var env = ProcessInfo.processInfo.environment
        env["LYNKO_INHERITED_PATH"] = inherited
        task.environment = env
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while task.isRunning {
            if ProcessInfo.processInfo.systemUptime >= deadline {
                task.terminate()
                let grace = ProcessInfo.processInfo.systemUptime + 0.5
                while task.isRunning && ProcessInfo.processInfo.systemUptime < grace {
                    Thread.sleep(forTimeInterval:0.025)
                }
                if task.isRunning {
                    let pid = task.processIdentifier
                    _ = Darwin.kill(pid,SIGKILL)
                    let forcedDeadline = ProcessInfo.processInfo.systemUptime + 1
                    while task.isRunning && ProcessInfo.processInfo.systemUptime < forcedDeadline {
                        Thread.sleep(forTimeInterval:0.025)
                    }
                    if task.isRunning {
                        throw NSError(domain:"Lynko",code:Int(ETIMEDOUT),userInfo:[NSLocalizedDescriptionKey:"No se pudo confirmar el cierre del resolvedor PHP."])
                    }
                }
                throw URLError(.timedOut)
            }
            Thread.sleep(forTimeInterval:0.025)
        }
        try output.close()
        let data = try Data(contentsOf:outputURL)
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
        checks.addOperation {
            do {
                let data = try run("resolve",site,preferred,folder)
                let result = try JSONDecoder().decode(PHPResolution.self,from:data)
                DispatchQueue.main.async { completion(result) }
            } catch {
                let detail = (error as? URLError)?.code == .timedOut ? "La comprobación de PHP tardó demasiado. Revisa que el ejecutable configurado responda y vuelve a intentarlo." : error.localizedDescription
                let result = PHPResolution(path:"",message:"No se pudo comprobar PHP. " + detail,version:nil)
                DispatchQueue.main.async { completion(result) }
            }
        }
    }
}

extension Model {
    func startPHP(_ site:Site,queue:Bool) {
        guard !Tools.shared.updating else { return }
        let port = queue ? site.worker : site.port
        guard !starting.contains(port), !running.contains(port),
              !processes.contains(where:{ $0.port == port && !["failed","stopped"].contains($0.state) }) else { return }
        let generation = launchGeneration
        let request = UUID()
        launchIDs[port] = request
        if !queue { startupFailures.removeValue(forKey:site.id) }
        error = ""
        starting.insert(port)
        PHPResolver.resolve(ProjectRuntimeProfile.load(site.root).phpPath ?? site.php,site.root) { [weak self] result in
            guard let owner = self, owner.launchIDs[port] == request else { return }
            guard let current = owner.sites.first(where:{ $0.id == site.id }),
                  current.port == site.port, current.php == site.php else {
                owner.launchIDs.removeValue(forKey:port)
                owner.starting.remove(port)
                return
            }
            guard !result.path.isEmpty else {
                owner.launchIDs.removeValue(forKey:port)
                owner.starting.remove(port)
                owner.phpVersions.removeValue(forKey:port)
                owner.phpPaths.removeValue(forKey:port)
                owner.error = current.name + " · " + result.message
                if !queue { owner.startupFailures[current.id] = result.message }
                return
            }
            let flags:Int32 = current.mode + (queue ? 1 : 0)
            processLifecycleQueue.async {
                let stillRequested = DispatchQueue.main.sync {
                    owner.launchGeneration == generation && owner.launchIDs[port] == request
                }
                guard stillRequested else { return }
                let failure = message(run_job(current.root,result.path,current.log,port,flags,resources.path))
                DispatchQueue.main.async {
                    guard owner.launchIDs[port] == request else { return }
                    owner.launchIDs.removeValue(forKey:port)
                    owner.starting.remove(port)
                    if failure.isEmpty {
                        owner.phpPaths[port] = result.path
                        if let version = result.version { owner.phpVersions[port] = version }
                    } else {
                        owner.phpVersions.removeValue(forKey:port)
                        owner.phpPaths.removeValue(forKey:port)
                        owner.error = current.name + " · " + failure
                        if !queue { owner.startupFailures[current.id] = failure }
                    }
                    owner.refresh()
                }
            }
        }
    }

    func artisan(_ site:Site,_ command:String) {
        PHPResolver.resolve(ProjectRuntimeProfile.load(site.root).phpPath ?? site.php,site.root) { [weak self] result in
            guard let owner = self else { return }
            guard !result.path.isEmpty else { owner.error = result.message; return }
            owner.error = ""
            Tools.shared.start("artisan",result.path,["artisan",command],site.root)
        }
    }
}
