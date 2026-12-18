import Foundation
import XCTest
@testable import PhoneAgentCore

final class LanguageQualityTests: XCTestCase {
    func testExactDDOLookupSkipsAmbiguousOrCompoundRequests() {
        let reply = AgentLanguage.localAnswer(for:"Kan du kort forklare, hvad det betyder at tale med store bogstaver?")
        XCTAssertTrue(reply?.contains("kritiske mening") == true)
        XCTAssertNil(AgentLanguage.localAnswer(for:"Forklar udtrykket »tale med store bogstaver« på svensk."))
        XCTAssertNil(AgentLanguage.localAnswer(for:"Hvad betyder lang næse, og hvornår bruges det?"))
        XCTAssertNil(AgentLanguage.localAnswer(for:"Hvad betyder lang næse? Gem svaret."))
        XCTAssertNil(AgentLanguage.localAnswer(for:"Hvad betyder lang næse i denne tekst?"))
        XCTAssertNil(AgentLanguage.localAnswer(for:"Hvad betyder lang? Næse."))
        XCTAssertNil(AgentLanguage.localAnswer(for:"Hvad betyder 'skov i dagligstuen'?"))
    }

    func testLocalizedSortingKeepsDuplicatesAndDirectionBoundaries() {
        XCTAssertEqual(AgentLanguage.localAnswer(for:"Sæt ordene i alfabetisk rækkefølge. Øst, blomst, æble, ål, blomst."),"blomst, blomst, æble, Øst, ål")
        XCTAssertEqual(AgentLanguage.localAnswer(for:"Sortér alfabetisk:\nZebra\nØkse\nBog"),"Bog\nZebra\nØkse")
        XCTAssertEqual(AgentLanguage.localAnswer(for:"Sortér i svensk alfabetisk rækkefølge: Älg, Ö, Å."),"Å, Älg, Ö")
        for text in ["Sortér alfabetisk og gem: ål, ko", "Sortér alfabetisk: æble, øl. Vis også prisen.",
                     "Sortér i omvendt alfabetisk rækkefølge: frugt, bær.", "Hvilket bogstav kommer før ø i det danske alfabet?",
                     "Sortér i tysk alfabetisk rækkefølge: Äpfel, Baum.",
                     "Sortér og oversæt alfabetisk: ost, smør.",
                     "Sortér ikke alfabetisk: øl, æbler"] {
            XCTAssertNil(AgentLanguage.localAnswer(for:text), text)
        }
    }

    func testListPresentationInstructionsDoNotEnterTheData() {
        XCTAssertEqual(AgentLanguage.localAnswer(for:"Sortér mine grøntsager alfabetisk. Kun listen: Porre, kål, ært."), "kål, Porre, ært")
        XCTAssertEqual(AgentLanguage.localAnswer(for:"Sort these cities alphabetically: Prague, Dublin, Oslo. Return only the names."),"Dublin, Oslo, Prague")
        XCTAssertEqual(AgentLanguage.localAnswer(for:"Sortér farver alfabetisk: lilla, sort, gul. Skriv ét ord pr linje."), "gul\nlilla\nsort")
        XCTAssertNil(AgentLanguage.localAnswer(for:"Sort these words alphabetically: pear, peach. Explain why."))
        XCTAssertNil(AgentLanguage.localAnswer(for:"Sortér farver alfabetisk: blå, gul. Giv listen i omvendt rækkefølge."))
    }

    func testSpellingDoesNotDropNamesDatesOrTriggerCommands() {
        let request = "Ret kun stavefejlen i »Send et brev til Astrid på onsddag kl. 17«. Giv mig kun sætningen."
        XCTAssertTrue(AgentChatIntent.quotedWriting(request))
        XCTAssertEqual(AgentChatIntent.classify(request,hasSharedMaterial:false),.conversation)
        XCTAssertNil(AgentLanguage.revisionHint(for: request, answer:"Send et brev til Astrid på onsdag kl. 17"))
        for bad in ["Send et brev til Astrid på onsdag kl. 18", "Send et brev til Astrid på onsddag kl. 17",
                    "Send et brev til Astri på onsddag kl. 17",
                    "Send et brev til Poul på onsdag kl. 17", "Send et brev på onsdag kl. 17"] {
            XCTAssertNotNil(AgentLanguage.revisionHint(for:request,answer:bad),bad)
        }
        XCTAssertFalse(AgentChatIntent.quotedWriting("Ret stavefejlen i »Hej« og send teksten."))
        XCTAssertNil(AgentLanguage.spellingPassage(in:"Ret kun stavefejlen i »Hej« og oversæt."))
    }

    func testTranslationPrioritizesExplicitTargetOutsideSource() {
        let quote = "Hvordan siger man »Send mig en besked på engelsk« på norsk?"
        XCTAssertTrue(AgentLanguage.guidance(quote)?.contains("Norwegian Bokmål") == true)
        XCTAssertNotNil(AgentLanguage.revisionHint(for:quote,answer:"Send mig en besked på engelsk"))
        XCTAssertNil(AgentLanguage.revisionHint(for:quote,answer:"Send meg en melding på engelsk"))
        XCTAssertNil(AgentLanguage.revisionHint(for:"Oversæt »Oslo« til norsk.",answer:"Oslo"))
        XCTAssertTrue(AgentLanguage.guidance("Oversæt til svensk: Luk vinduet nu.")?.contains("Swedish") == true)
        XCTAssertFalse(AgentLanguage.translation("Oversæt »Hej« til fransk og send det til Jon."))
    }
}
