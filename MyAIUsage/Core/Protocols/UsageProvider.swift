public protocol UsageProvider: Sendable {
  var id: ProviderID { get }
  var name: String { get }
  func fetchUsage() async throws -> UsageSnapshot
}
