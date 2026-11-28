import Foundation

/// Reads the object/image-map subset exported by Tiled. Tile rendering is not needed:
/// the painted village remains the background and its paths/hotspots are editable data.
struct VillageStageMap {
    let aspect: CGFloat
    let anchors: [String: CGPoint]
    let paths: [String: [CGPoint]]
    static let required = ["plaza", "cemetery", "creator", "research", "video", "cafe", "sleep",
                           "building.research", "building.video", "building.cafe", "building.sleep"]
    static let bundled: VillageStageMap? = {
        guard let url = Bundle.main.url(forResource: "village", withExtension: "tmj", subdirectory: "Village/layout")
            ?? Bundle.main.url(forResource: "village", withExtension: "tmj", subdirectory: "layout"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? VillageStageMap(data: data)
    }()

    private struct Map: Decodable {
        let width: Double
        let height: Double
        let tilewidth: Double
        let tileheight: Double
        let layers: [Layer]
    }
    private struct Layer: Decodable {
        let name: String
        let type: String
        let objects: [Object]?
    }
    private struct Object: Decodable {
        struct Point: Decodable { let x: Double; let y: Double }
        let name: String
        let x: Double
        let y: Double
        let polyline: [Point]?
    }

    init(data: Data) throws {
        guard data.count < 250_000 else { throw CocoaError(.fileReadCorruptFile) }
        let map = try JSONDecoder().decode(Map.self, from: data)
        let width = map.width * map.tilewidth, height = map.height * map.tileheight
        guard width.isFinite, height.isFinite, width > 0, height > 0, width <= 20_000, height <= 20_000 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var anchors: [String: CGPoint] = [:], paths: [String: [CGPoint]] = [:]
        func normalized(_ x: Double, _ y: Double) throws -> CGPoint {
            guard x.isFinite, y.isFinite, (0...width).contains(x), (0...height).contains(y) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return CGPoint(x: x / width, y: y / height)
        }
        for layer in map.layers where layer.type == "objectgroup" {
            for object in layer.objects ?? [] {
                if layer.name == "anchors", Self.required.contains(object.name) {
                    guard anchors[object.name] == nil else { throw CocoaError(.fileReadCorruptFile) }
                    anchors[object.name] = try normalized(object.x, object.y)
                } else if layer.name == "paths", ["research", "video", "cafe", "sleep"].contains(object.name) {
                    guard paths[object.name] == nil, let line = object.polyline, (2...64).contains(line.count) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    paths[object.name] = try line.map { try normalized(object.x + $0.x, object.y + $0.y) }
                }
            }
        }
        guard Self.required.allSatisfy({ anchors[$0] != nil }) else { throw CocoaError(.fileReadCorruptFile) }
        for zone in ["research", "video", "cafe", "sleep"] {
            guard let path = paths[zone], let start = path.first, let end = path.last,
                  let entrance = anchors[zone], let plaza = anchors["plaza"],
                  hypot(start.x - entrance.x, start.y - entrance.y) < 0.00001,
                  hypot(end.x - plaza.x, end.y - plaza.y) < 0.00001 else { throw CocoaError(.fileReadCorruptFile) }
        }
        self.aspect = width / height; self.anchors = anchors; self.paths = paths
    }

    func route(from: String, to: String) -> [CGPoint]? {
        guard let start = paths[from], let end = paths[to] else { return nil }
        if from == to { return [start[0]] }
        return start + Array(end.reversed().dropFirst())
    }
}
