import Foundation
import HubCore

/// The client the app, its previews, UI tests and screenshots run on without a server.
///
/// It is the real `HubClient` in front of `MockServer`, an in-memory hub that serves the fixtures
/// and applies writes, so headers, status codes, `304`s and errors take the same path as in
/// production. Writes change what later reads return, so a UI walk stays coherent.
public actor MockHubClient: HubClientProtocol {
    public nonisolated let server: MockServer
    private let client: HubClient

    public init(options: MockOptions = .preview, onUnauthorized: @escaping HubClient.UnauthorizedHandler = {}) {
        let server = MockServer(options: options)
        self.server = server
        self.client = HubClient(
            configuration: HubClient.Configuration(host: MockServer.host)!,
            transport: server,
            token: { MockServer.token },
            onUnauthorized: onUnauthorized)
    }

    public func fetch<Response: Sendable>(
        _ endpoint: Endpoint<Response>, ifNoneMatch etag: String?
    ) async throws(APIError) -> Fetched<Response> {
        try await client.fetch(endpoint, ifNoneMatch: etag)
    }

    public func perform(_ request: RequestDescriptor) async throws(APIError) -> RawResponse {
        try await client.perform(request)
    }

    // MARK: Controls for tests and debug menus

    public func setOffline(_ offline: Bool) async { await server.setOffline(offline) }

    public func setLatency(_ latency: Duration) async { await server.setLatency(latency) }

    /// Makes every request matching `pattern` (`"GET /dev"`, `"POST /reminders/*/done"`) fail with `error`.
    public func fail(_ pattern: String, with error: APIError) async { await server.fail(pattern, with: error) }

    public func clearFailures() async { await server.clearFailures() }

    /// The computers' own switch for the modes of ACP agents that ask nothing (`skip-all allow`): off by default.
    public func allowSkipAll(_ on: Bool) async { await server.allowSkipAll(on) }

    public func recordedRequests() async -> [MockServer.RecordedRequest] { await server.recorded }
}
