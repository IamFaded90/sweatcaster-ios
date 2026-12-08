
import Foundation

@main struct ArcadeIdentityChecks {
    static func main() throws {
        var header = Array(repeating: UInt8(0), count: ArcadeHeaderIdentity.readLimit)
        header.replaceSubrange(0xa0..<0xa0 + 8, with: "DEMO CART".utf8.prefix(8))
        header.replaceSubrange(0xac..<0xb0, with: "ZZ9J".utf8)
        header[0xb2] = 0x96
        header[0xbd] = header[0xa0..<0xbd].reduce(UInt8(0)) { $0 &- $1 } &- 0x19
        let actual = ArcadeHeaderIdentity.parse(Data(header), system: .gameBoyAdvance)
        precondition(actual == .init(title: "DEMO CAR", productCode: "ZZ9J"))
        let game = ArcadeGame(id: UUID(), title: "Min fil", system: .gameBoyAdvance,
                              fileName: "game.gba", imported: Date(), headerIdentity: actual)
        precondition(game.matches(console: .gameBoyAdvance, search: "zz9j", favoritesOnly: false))
        precondition(!game.matches(console: .ds, search: "zz9j", favoritesOnly: false))
        let restored = try JSONDecoder().decode(ArcadeGame.self, from: JSONEncoder().encode(game))
        precondition(restored == game)
        let legacy = ArcadeGame(id: UUID(), title: "Ældre spil", system: .nes, fileName: "game.nes", imported: Date())
        let oldRecord = try JSONDecoder().decode(ArcadeGame.self, from: JSONEncoder().encode(legacy))
        precondition(oldRecord == legacy && oldRecord.headerIdentity == nil)
        header[0xbd] ^= 1
        precondition(ArcadeHeaderIdentity.parse(Data(header), system: .gameBoyAdvance) == nil)
        precondition(ArcadeHeaderIdentity.parse(Data(header.prefix(4)), system: .gameBoyAdvance) == nil)
        var gb = Array(repeating: UInt8(0), count: 0x150)
        gb.replaceSubrange(0x134..<0x139, with: "HELLO".utf8)
        gb[0x14d] = gb[0x134..<0x14d].reduce(UInt8(0)) { ($0 &- $1) &- 1 }
        precondition(ArcadeHeaderIdentity.parse(Data(gb), system: .gameBoy)?.title == "HELLO")
        print("PASS: verified header data, stored metadata compatibility, library search and refusal of corrupted/truncated headers")
    }
}
