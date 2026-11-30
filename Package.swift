// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "MyAIUsage",
  platforms: [.macOS(.v14)],
  products: [.executable(name: "MyAIUsage", targets: ["MyAIUsage"])],
  targets: [
    .target(
      name: "UsageCore", path: "MyAIUsage",
      exclude: ["App", "Features", "Resources"], sources: ["Core", "Providers"]
    ),
    .executableTarget(
      name: "MyAIUsage", dependencies: ["UsageCore"], path: "MyAIUsage",
      exclude: ["Core", "Providers", "Resources"], sources: ["App", "Features"]
    ),
    .testTarget(
      name: "UsageTests", dependencies: ["UsageCore"], path: "Tests",
      resources: [.copy("Fixtures")]
    )
  ]
)
