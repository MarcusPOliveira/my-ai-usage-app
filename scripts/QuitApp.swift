import AppKit
import Foundation

let arguments = CommandLine.arguments
let targets = Set(arguments.dropFirst(2).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
let running = NSRunningApplication.runningApplications(withBundleIdentifier: arguments[1]).filter {
  guard let path = $0.bundleURL?.resolvingSymlinksInPath().path else { return false }
  return targets.contains(path)
}
for app in running where !app.isTerminated { _ = app.terminate() }
let deadline = Date.now.addingTimeInterval(12)
while running.contains(where: { !$0.isTerminated }), Date.now < deadline {
  RunLoop.current.run(until: Date.now.addingTimeInterval(0.1))
}
if running.contains(where: { !$0.isTerminated }) {
  FileHandle.standardError.write(Data("Encerre o My AI Usage antes de continuar.\n".utf8))
  exit(1)
}
