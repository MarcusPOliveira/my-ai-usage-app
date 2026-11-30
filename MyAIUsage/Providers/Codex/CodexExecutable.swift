import Foundation

public struct CodexExecutable: Sendable {
  public let url: URL
  public let environment: [String: String]

  public init(url: URL, environment: [String: String]) {
    self.url = url
    self.environment = environment
  }

  public static func locate(override: String, home: URL = .homeDirectory) throws -> Self {
    let fs = FileManager.default
    var env = ProcessInfo.processInfo.environment
    let fixed = [
      ".local/bin", ".npm-global/bin", ".npm/bin", ".local/share/npm/bin", ".local/share/pnpm",
      "Library/pnpm", ".pnpm", ".volta/bin", ".asdf/shims", ".local/share/mise/shims", ".nix-profile/bin"
    ].map { home.appending(path: $0).path }
    let managers = [".nvm/versions/node", ".local/share/mise/installs/node", ".asdf/installs/node",
                    ".local/share/fnm/node-versions", "Library/Application Support/fnm/node-versions"]
    let versions = managers.flatMap { manager -> [String] in
      let root = home.appending(path: manager)
      return (try? fs.contentsOfDirectory(atPath: root.path))?.sorted {
        $0.compare($1, options: .numeric) == .orderedDescending
      }.flatMap { version in
        let install = root.appending(path: version)
        return [install.appending(path: "bin").path, install.appending(path: "installation/bin").path]
      } ?? []
    }
    let custom = override.trimmingCharacters(in: .whitespacesAndNewlines)
    let inherited = (env["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
    let prefixes = [env["PNPM_HOME"], env["NVM_BIN"], env["npm_config_prefix"].map { "\($0)/bin" }]
      .compactMap { $0 }.filter { $0.hasPrefix("/") }
    let directories = prefixes + inherited + fixed + versions + [
      "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
    ]
    let candidates = custom.isEmpty
      ? directories.map { URL(fileURLWithPath: $0).appending(path: "codex") }
      : [URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)]
    guard custom.isEmpty || custom.hasPrefix("/") || custom.hasPrefix("~/") else {
      throw ProviderStatus.invalidExecutable
    }
    for candidate in candidates {
      var isDirectory: ObjCBool = false
      guard fs.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
            !isDirectory.boolValue, fs.isExecutableFile(atPath: candidate.path)
      else { continue }
      let paths = [candidate.deletingLastPathComponent().path,
                   candidate.resolvingSymlinksInPath().deletingLastPathComponent().path] + directories
      var seen = Set<String>()
      let unique = paths.filter { seen.insert($0).inserted }
      if needsNode(candidate), !unique.contains(where: { fs.isExecutableFile(atPath: "\($0)/node") }) {
        if !custom.isEmpty { throw ProviderStatus.invalidExecutable }
        continue
      }
      env["PATH"] = unique.joined(separator: ":")
      return Self(url: candidate, environment: env)
    }
    throw custom.isEmpty ? ProviderStatus.missingExecutable : ProviderStatus.invalidExecutable
  }

  private static func needsNode(_ url: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    let prefix = (try? handle.read(upToCount: 512)) ?? Data()
    let line = String(decoding: prefix.prefix(while: { $0 != 10 }), as: UTF8.self)
    return line.hasPrefix("#!") && line.split(separator: " ").last == "node"
  }
}
