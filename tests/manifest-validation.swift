import Foundation
import Darwin

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { fputs("FAIL: \(message)\n", stderr); exit(1) }
}
let root=FileManager.default.temporaryDirectory.appendingPathComponent("lynko-manifest-test-\(UUID().uuidString)",isDirectory:true)
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:root) }
func write(_ text:String) throws { try text.write(to:root.appendingPathComponent("lynko.json"),atomically:true,encoding:.utf8) }
try write("{\"schema\":1,\"runtime\":{\"php\":\"8.4\",\"node\":\"22\"},\"web\":{\"public\":\"public\"}}")
let valid = try LynkoManifest.load(projectRoot:root)
expect(valid != nil,"valid schema 1")
try write("{\"schema\":9}")
do { _ = try LynkoManifest.load(projectRoot:root); expect(false,"future schema must fail") } catch {}
try write("{\"schema\":1,\"web\":{\"public\":\"../outside\"}}")
do { _ = try LynkoManifest.load(projectRoot:root); expect(false,"parent traversal must fail") } catch {}
try write("{\"schema\":1,\"web\":{\"public\":\"/tmp\"}}")
do { _ = try LynkoManifest.load(projectRoot:root); expect(false,"absolute path must fail") } catch {}
let outside=FileManager.default.temporaryDirectory.appendingPathComponent("lynko-manifest-outside-\(UUID().uuidString)")
try FileManager.default.createDirectory(at:outside,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:outside) }
try FileManager.default.createSymbolicLink(at:root.appendingPathComponent("public"),withDestinationURL:outside)
try write("{\"schema\":1,\"web\":{\"public\":\"public\"}}")
do { _ = try LynkoManifest.load(projectRoot:root); expect(false,"symlink escape must fail") } catch {}
try write("{\"schema\":1}")
let minimal = try LynkoManifest.load(projectRoot:root)
expect(minimal != nil,"minimal manifest")
print("OK: lynko.json schema, traversal, absolute path and symlink tests")
