import Foundation

/// Pure value type so a bot's saved portrait survives reordering and renaming.
struct LabHumanStyle: Equatable, Codable, Sendable {
    enum Face: String, CaseIterable, Codable, Sendable { case soft, angular, round }
    enum Hair: String, CaseIterable, Codable, Sendable { case waves, curls, bob, crest, shaved }
    enum HairColor: String, CaseIterable, Codable, Sendable { case copper, chestnut, ink, honey, silver }
    enum Skin: String, CaseIterable, Codable, Sendable { case porcelain, peach, olive, bronze, umber, cocoa }
    enum Iris: String, CaseIterable, Codable, Sendable { case almond, hazel, jade, ocean, slate }
    enum Outfit: String, CaseIterable, Codable, Sendable { case lavender, mint, apricot, denim, midnight }
    enum Energy: String, CaseIterable, Codable, Sendable { case calm, natural, spirited }
    var face: Face
    var hair: Hair
    var hairColor: HairColor
    var skin: Skin
    var iris: Iris
    var outfit: Outfit
    var energy: Energy
    var freckles: Bool = false
    var beard: Bool = false
    var glasses: Bool = false

    static func preset(_ look: LabLook) -> Self {
        switch look {
        case .iris: return Self(face:.soft, hair:.waves, hairColor:.copper, skin:.peach, iris:.jade,
                                outfit:.lavender, energy:.natural, freckles:true)
        case .moss: return Self(face:.angular, hair:.curls, hairColor:.ink, skin:.umber, iris:.almond,
                                outfit:.mint, energy:.calm, beard:true)
        case .ember: return Self(face:.round, hair:.bob, hairColor:.ink, skin:.olive, iris:.hazel,
                                 outfit:.apricot, energy:.spirited)
        case .sea: return Self(face:.angular, hair:.crest, hairColor:.chestnut, skin:.bronze, iris:.ocean,
                               outfit:.denim, energy:.natural, glasses:true)
        }
    }
}
