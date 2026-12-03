import Foundation
import Testing
@testable import NyaEHCore

@Suite("Network proxy and connectivity")
struct NetworkConnectivityTests {
    @Test("proxy settings build HTTP and SOCKS dictionaries")
    func proxySettingsBuildDictionaries() throws {
        let http = NetworkProxySettings(isEnabled: true, type: .http, host: "127.0.0.1", port: 7890)
        let httpDictionary = try #require(http.connectionProxyDictionary)
        #expect(httpDictionary[kCFNetworkProxiesHTTPEnable as String] as? Bool == true)
        #expect(httpDictionary[kCFNetworkProxiesHTTPProxy as String] as? String == "127.0.0.1")
        #expect(httpDictionary[kCFNetworkProxiesHTTPPort as String] as? Int == 7890)
        #expect(httpDictionary[kCFNetworkProxiesHTTPSEnable as String] as? Bool == true)

        let socks = NetworkProxySettings(isEnabled: true, type: .socks, host: "localhost", port: 1080)
        let socksDictionary = try #require(socks.connectionProxyDictionary)
        #expect(socksDictionary[kCFNetworkProxiesSOCKSEnable as String] as? Bool == true)
        #expect(socksDictionary[kCFNetworkProxiesSOCKSProxy as String] as? String == "localhost")
        #expect(socksDictionary[kCFNetworkProxiesSOCKSPort as String] as? Int == 1080)
        #expect(NetworkProxySettings(isEnabled: false, type: .http, host: "127.0.0.1", port: 7890).connectionProxyDictionary == nil)
    }

    @Test("connectivity treats 2xx and 3xx as success")
    func connectivityTreatsSuccessfulStatusCodesAsSuccess() async {
        let client = MockConnectivityHTTPClient(statusCodes: [204, 302, 500])
        let service = NetworkConnectivityService(httpClient: client)

        let proxy = await service.testProxy(settings: .init(isEnabled: true, type: .http, host: "127.0.0.1", port: 7890))
        let github = await service.testGitHub(proxySettings: .init())
        let ehentai = await service.testEHentai(configuration: .init(site: .eHentai))

        #expect(proxy.success)
        #expect(github.success)
        #expect(!ehentai.success)
        #expect(ehentai.statusCode == 500)
    }

    @Test("ExHentai test uses cookies when complete otherwise falls back")
    func exhentaiTestUsesCookiesWhenCompleteOtherwiseFallsBack() async throws {
        let client = MockConnectivityHTTPClient(statusCodes: [200, 200])
        let service = NetworkConnectivityService(httpClient: client)

        _ = await service.testEHentai(configuration: .init(site: .exHentai))
        _ = await service.testEHentai(
            configuration: .init(
                site: .exHentai,
                igneous: "igneous",
                ipbPassHash: "pass",
                ipbMemberID: "member"
            )
        )

        let requests = await client.requests
        let first = try #require(requests.first)
        let second = try #require(requests.dropFirst().first)
        #expect(first.url?.host == "e-hentai.org")
        #expect(first.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(second.url?.host == "exhentai.org")
        #expect(second.value(forHTTPHeaderField: "Cookie")?.contains("igneous=igneous") == true)
    }

    @Test("update feed uses anonymous GET and system networking")
    func updateFeedUsesAnonymousGETAndSystemNetworking() async throws {
        let client = MockConnectivityHTTPClient(statusCodes: [200])
        let service = NetworkConnectivityService(httpClient: client)

        _ = await service.testUpdateFeed()

        let requests = await client.requests
        let proxySettings = await client.proxySettings
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        let proxy = try #require(proxySettings.first)
        #expect(request.url == UpdateManager.feedURL)
        #expect(request.url?.absoluteString == "https://raw.githubusercontent.com/XKLZ/NyaEH-Public/main/updates/appcast.xml")
        #expect(request.httpMethod == "GET")
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(!request.httpShouldHandleCookies)
        #expect(proxy == NetworkProxySettings())
        #expect(!proxy.isEnabled)
        #expect(proxy.connectionProxyDictionary == nil)
        #expect(URLSessionConfiguration.nyaehDefault(proxySettings: proxy).connectionProxyDictionary == nil)
    }

    @Test("update feed accepts only final HTTP 200", arguments: [200, 204, 302, 403, 404])
    func updateFeedAcceptsOnlyHTTP200(statusCode: Int) async {
        let service = NetworkConnectivityService(httpClient: MockConnectivityHTTPClient(statusCodes: [statusCode]))

        let result = await service.testUpdateFeed()

        #expect(result.success == (statusCode == 200))
        #expect(result.statusCode == statusCode)
        #expect(result.message.contains("raw.githubusercontent.com"))
        #expect(result.message.contains("HTTP \(statusCode)"))
    }

    @Test("update feed reports offline and timeout errors", arguments: [URLError.Code.notConnectedToInternet, .timedOut])
    func updateFeedReportsNetworkErrors(code: URLError.Code) async {
        let error = URLError(code)
        let service = NetworkConnectivityService(httpClient: MockConnectivityHTTPClient(error: error))

        let result = await service.testUpdateFeed()

        #expect(!result.success)
        #expect(result.statusCode == nil)
        #expect(result.message.contains("raw.githubusercontent.com"))
        #expect(result.message.contains(error.localizedDescription))
    }

    @Test("tag translation diagnostic retains its download URL and app proxy")
    func tagTranslationRetainsDownloadURLAndAppProxy() async throws {
        let client = MockConnectivityHTTPClient(statusCodes: [302])
        let service = NetworkConnectivityService(httpClient: client)
        let proxy = NetworkProxySettings(isEnabled: true, type: .socks, host: "localhost", port: 1080)

        let result = await service.testGitHub(proxySettings: proxy)

        let requests = await client.requests
        let proxySettings = await client.proxySettings
        let request = try #require(requests.first)
        #expect(request.url == GitHubEhTagTranslationRemoteClient().url)
        #expect(request.url?.absoluteString == "https://github.com/EhTagTranslation/Database/releases/latest/download/db.text.json")
        #expect(request.httpMethod == "GET")
        #expect(proxySettings == [proxy])
        #expect(result.success)
        #expect(result.statusCode == 302)
    }
}

private actor MockConnectivityHTTPClient: NetworkConnectivityHTTPClient {
    private var responses: [Result<Int, URLError>]
    private(set) var requests: [URLRequest] = []
    private(set) var proxySettings: [NetworkProxySettings] = []

    init(statusCodes: [Int]) {
        responses = statusCodes.map { .success($0) }
    }

    init(error: URLError) {
        responses = [.failure(error)]
    }

    func statusCode(for request: URLRequest, proxySettings: NetworkProxySettings) async throws -> Int {
        requests.append(request)
        self.proxySettings.append(proxySettings)
        return try responses.removeFirst().get()
    }
}
