import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(SwiftUI)
import SwiftUI
#endif

enum LabPrecipitation: Equatable {
    case dry, rain, snow

    init(code: Int) {
        switch code {
        case 71...77, 85, 86: self = .snow
        case 51...67, 80...82, 95...99: self = .rain
        default: self = .dry
        }
    }

    struct Report: Decodable {
        struct Current: Decodable { let weather_code: Int }
        let current: Current
    }

    static func fetch(grid: String, session: URLSession = .shared) async throws -> Self {
        let parts = grid.split(separator: ",")
        guard parts.count == 2,
              let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(parts[0])&longitude=\(parts[1])&current=weather_code")
        else { throw URLError(.badURL) }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return Self(code: try JSONDecoder().decode(Report.self, from: data).current.weather_code)
    }
}

#if canImport(SwiftUI)
struct LabWeatherVeil: View {
    let condition: LabPrecipitation
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduced)) { frame in
            Canvas { canvas, size in
                let snow = condition == .snow
                let time = reduced ? 0 : frame.date.timeIntervalSinceReferenceDate
                for index in 0..<32 {
                    let x = Double(index * 47 % 101) / 101 * size.width
                    let y = (Double(index * 19) + time * (snow ? 9 : 45)).truncatingRemainder(dividingBy: max(1, size.height))
                    let rect = CGRect(x: x, y: y, width: snow ? 3 : 1, height: snow ? 3 : 8)
                    canvas.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.55)))
                }
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}
#endif
