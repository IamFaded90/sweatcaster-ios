import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private final class StubForecast: URLProtocol {
    static var status = 200
    static var payload = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "api.open-meteo.com")
        precondition(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "56.7")
        let response = HTTPURLResponse(url: url, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct LabWeatherChecks {
    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubForecast.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        for (code, expected) in [(0, LabPrecipitation.dry), (63, .rain), (75, .snow), (85, .snow), (95, .rain)] {
            StubForecast.payload = "{\"current\":{\"weather_code\":\(code)}}"
            let actual = try await LabPrecipitation.fetch(grid: "56.7,9.3", session: session)
            precondition(actual == expected)
        }
        for status in [503, 200] {
            StubForecast.status = status
            StubForecast.payload = "{}"
            do {
                _ = try await LabPrecipitation.fetch(grid: "56.7,9.3", session: session)
                fatalError("Unavailable or malformed forecasts must not produce precipitation")
            } catch {}
        }
        print("PASS local weather, precipitation categories, service failure and invalid payload")
    }
}
