import Foundation
struct LynkoManifest: Decodable {
    struct Runtime: Decodable { let php:String?; let node:String? }
    struct Services: Decodable { let database:String?; let redis:Bool? }
    struct Web: Decodable { let `public`:String? }
    let schema:Int; let runtime:Runtime?; let services:Services?; let web:Web?
    enum ManifestError:LocalizedError {
        case schema(Int), unsafePath(String), missingRoot
        var errorDescription:String? {
            switch self { case .schema(let n):return "lynko.json schema \(n) no es compatible; se admite schema 1."
            case .unsafePath(let p):return "web.public debe ser una ruta relativa dentro del proyecto: "+p
            case .missingRoot:return "No existe el directorio del proyecto." }
        }
    }
    static func load(projectRoot:URL)throws->LynkoManifest? {
        let fm=FileManager.default, root=projectRoot.standardizedFileURL.resolvingSymlinksInPath()
        var directory:ObjCBool=false
        guard fm.fileExists(atPath:root.path,isDirectory:&directory),directory.boolValue else {throw ManifestError.missingRoot}
        let file=root.appendingPathComponent("lynko.json")
        guard fm.fileExists(atPath:file.path) else{return nil}
        let value=try JSONDecoder().decode(LynkoManifest.self,from:Data(contentsOf:file))
        guard value.schema == 1 else{throw ManifestError.schema(value.schema)}
        if let relative=value.web?.public {
            guard !relative.isEmpty && !relative.hasPrefix("/") && !relative.contains("\\") &&
                !relative.split(separator:"/").contains("..") else{throw ManifestError.unsafePath(relative)}
            let target=root.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
            let prefix=root.path.hasSuffix("/") ? root.path:root.path+"/"
            guard target.path == root.path || target.path.hasPrefix(prefix) else{throw ManifestError.unsafePath(relative)}
        }
        return value
    }
}
