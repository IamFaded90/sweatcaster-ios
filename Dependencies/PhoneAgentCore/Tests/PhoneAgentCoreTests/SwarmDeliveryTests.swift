import Foundation
import XCTest
@testable import PhoneAgentCore

final class SwarmDeliveryTests: XCTestCase {
    func testRecipientDraftDoesNotImplyReadingAnAccountOrSending() {
        for goal in ["Du må ikke læse min indbakke eller sende noget. Skriv en venlig besked og bed om et svar.",
                     "Formulér en kort sms uden at sende den.", "Lav et udkast. Send det ikke."] {
            XCTAssertTrue(AgentIntent.inlineWriting(goal),goal)
            XCTAssertFalse(AgentIntent.needsEvidence(goal),goal)
        }
        XCTAssertEqual(AgentIntent.unsentBrief("Du må ikke åbne mail eller sende noget. Skriv en kort besked om prøven."), "Skriv en kort besked om prøven.")
        XCTAssertNil(AgentIntent.unsentBrief("Skriv en besked. Send ikke endnu, men send den i morgen."))
        XCTAssertNil(AgentIntent.unsentBrief("Skriv en besked med teksten «Send det ikke.»"))
        for step in ["Læs min indbakke", "Hent bilaget", "Gem en fil", "Tjek kalenderen", "Send bagefter", "Find dagsprisen", "Beregn 28 + 1"] {
            let goal = step + ". Skriv en kort besked. Send ikke endnu."
            XCTAssertFalse(AgentIntent.inlineWriting(goal),goal)
            XCTAssertTrue(AgentIntent.needsEvidence(goal),goal)
        }
    }

    func testReviewedExactAnswerCanRecoverInputCitationButNotGuessAnArtifact() throws {
        let calc = AgentCall(tool:"calculator", input:"8*12")
        let saved = AgentCall(tool:"document_create", input:#"{"title":"Optælling","text":"96"}"#)
        var task = AgentRecord(owner:UUID(),goal:"Gem antal som tal.",model:"phone")
        task.requiresArtifact = true
        task.calls = [calc,saved]
        task.receipts = [.init(call:calc,output:"96",verified:true), .init(call:saved,output:"ok",verified:true,changesData:true)]
        func match(_ answer:String = "96") -> UUID? {
            AgentDocumentInput.matchingSavedAnswer(answer, references:[calc.id], task:task)
        }
        XCTAssertNil(match())
        task.reviewedArtifacts = [saved.id]
        XCTAssertEqual(match(),saved.id)
        XCTAssertNil(match("96 eller 97"))
        XCTAssertNil(AgentDocumentInput.matchingSavedAnswer("96", references:[UUID()], task:task))
        task.deletedResults.insert(saved.id)
        XCTAssertNil(match())
    }

    func testIndependentCalculatorCannotVetoUsingAnInventedSubtotalOrPartialNumber() {
        let input = #"{"request":"Total med gebyr","source":"Ordre U22. 6 kasser à 15. Tillæg 19. Tidligere pris 12,25."}"#
        XCTAssertTrue(AgentResultReview.groundedOperands("6*15+19", in:input))
        for expression in ["90+19", "22+19", "15-25", "12+6", "19", "15/0", "6+15x"] {
            XCTAssertFalse(AgentResultReview.groundedOperands(expression, in:input), expression)
        }
    }

    func testAttachmentCheckReconstructsTheFullSourceBeforeReviewingAValidatedCalculation() throws {
        let read = AgentCall(tool:"source_read",input:"0")
        let calc = AgentCall(tool:"calculator",input:#"{"expression":"86+7"}"#)
        var task = AgentRecord(owner:UUID(),goal:"Beregn resultatet. Svar kun med tallet.",model:"phone")
        task.hasSharedFile = true
        task.context = "86 varer, afgang 12, tilgang 7."
        task.calls = [read,calc]
        task.receipts = [.init(call:read,output:try AgentSourceAccess.attachment(task.context,input:"0"),verified:true),
                         .init(call:calc,output:"93",verified:true)]
        let prompt = try XCTUnwrap(AgentResultReview.calculatedField(task,candidate:"93"))
        XCTAssertTrue(prompt.input.contains(task.context))
        XCTAssertFalse(prompt.input.contains("93"))
        XCTAssertFalse(prompt.input.contains("86+7"))
        XCTAssertEqual(prompt.expression,"86+7")
        task.context += " Senere tilføjelse."
        XCTAssertNil(try AgentResultReview.calculatedField(task,candidate:"93"))
    }

    func testIndependentReviewOmitsUntrustedMetadataAndPreviousDraft() throws {
        let list = AgentCall(tool:"workspace_list", input:"varer")
        let read = AgentCall(tool:"workspace_read", input:UUID().uuidString)
        let calc = AgentCall(tool:"calculator", input:"5*9+4")
        var task = AgentRecord(owner:UUID(),goal:"Gem kun tallet i en fil.",model:"phone")
        task.requiresArtifact = true
        task.calls = [list,read,calc]
        task.receipts = [.init(call:list,output:"not a source",verified:true),
                         .init(call:read,output:"Fil \(read.input) · varer.txt\n5 varer til 9 kr., tillæg 4 kr.",verified:true),
                         .init(call:calc,output:"49",verified:true)]
        let short = try XCTUnwrap(AgentResultReview.calculatedField(task,candidate:"49"))
        XCTAssertEqual(short.expression,"5*9+4")
        for extra in ["not a source", "varer.txt", "49",read.input] { XCTAssertFalse(short.input.contains(extra)) }
        XCTAssertNil(try AgentResultReview.calculatedField(task,candidate:"50"))
        task.deletedResults.insert(read.id)
        XCTAssertNil(try AgentResultReview.calculatedField(task,candidate:"49"))
    }

    func testLiteralFieldUsesReadTextNotFileHeaderOrPartialToken() {
        let read = AgentCall(tool: "workspace_read", input: UUID().uuidString)
        let text = "Fil \(read.input) · Opgave.txt\nModtageren er Anna Lund. Sendt fra Aarhus."
        var task = AgentRecord(owner: UUID(), goal: "Læs filen. Svar kun med modtageren.", model: "phone")
        task.calls = [read]
        task.receipts = [.init(call: read, output: text, verified: true)]
        XCTAssertEqual(AgentDelivery.form(task), .literalField)
        for value in ["Opgave", "Ann", "Navnet er Anna Lund.", "A.*s", "Anna\nLund"] {
            XCTAssertNotNil(AgentResultReview.literalFieldIssue(value, task: task))
        }
        XCTAssertNil(AgentResultReview.literalFieldIssue("Anna Lund", task: task))
        XCTAssertNil(AgentDelivery.singleValue("A123", task: task))
        task.deletedResults.insert(read.id)
        XCTAssertNil(AgentDelivery.form(task))
    }

    func testSingleTextFieldDoesNotOverrideCompoundEditsOrChangePermissions() {
        let read = AgentCall(tool: "source_read", input: "0")
        for (request, literal) in [
            ("Gem kun adressen fra tilbuddet.", true), ("Gem udelukkende varenavnet.", true),
            ("Gem kun adressen og navnet.", false), ("Gem ikke kun adressen.", false),
            ("Gem kun titlen på engelsk.", false), ("Gem en fil med alle oplysninger.", false)
        ] {
            var task = AgentRecord(owner: UUID(), goal: request, model: "phone")
            task.requiresArtifact = true
            task.hasSharedFile = true
            task.calls = [read]
            task.receipts = [.init(call: read, output: "Vej 23", verified: true)]
            XCTAssertEqual(AgentDelivery.form(task) == .literalField, literal, request)
            XCTAssertNil(task.approved)
            task.clarifications = ["Tilføj også datoen."]
            XCTAssertNil(AgentDelivery.form(task))
        }
    }

    func testNumericFinishDoesNotCoerceBooleanOrAlterTools() throws {
        let id = UUID().uuidString
        func sample(_ token: String) throws -> [String: Any] {
            let text = #"{"finish":\#(token),"evidence":["\#(id)"]}"#
            return try XCTUnwrap(AgentActionValidation.object(text))
        }
        XCTAssertEqual(PhoneAgentLoop.numericAnswer(try sample("47")), "47")
        XCTAssertEqual(PhoneAgentLoop.numericAnswer(try sample("-2.75")), "-2.75")
        XCTAssertEqual(PhoneAgentLoop.numericAnswer(try sample("0")), "0")
        for token in ["true", "false", "null", "[2]", "{}"] {
            XCTAssertNil(PhoneAgentLoop.numericAnswer(try sample(token)))
        }
        var mixed = try sample("8")
        mixed["tool"] = "send"
        XCTAssertNil(PhoneAgentLoop.numericAnswer(mixed))
        XCTAssertNil(PhoneAgentLoop.numericAnswer(["finish": 3, "evidence": ["invalid"]]))
        XCTAssertNil(PhoneAgentLoop.numericAnswer(["finish": 3, "evidence": [String]()]))
    }

    func testFreshExtractionTakesOnlyCompleteRead() throws {
        var task = AgentRecord(owner:UUID(),goal:"Gem kun den blå farvekode i en fil.",model:"phone",context:"Blå AZ391. Gul A8.")
        task.requiresArtifact = true; task.hasSharedFile = true
        task.answer = "OLD DRAFT"
        let read = AgentCall(tool:"source_read",input:"0")
        task.calls = [read]; task.receipts = [.init(call:read,output:try AgentSourceAccess.attachment(task.context,input:"0"),verified:true)]
        let source = try XCTUnwrap(AgentDelivery.extractionInput(task,candidate:"AZ391"))
        XCTAssertFalse(source.contains("OLD DRAFT"))
        let check = try XCTUnwrap(AgentResultReview.singleSource(task,candidate:"Geranium",purpose:.document))
        XCTAssertEqual(check.components(separatedBy:"AZ391").count,2)
        XCTAssertTrue(check.contains(task.goal))
        XCTAssertFalse(check.contains("OLD DRAFT"))
        XCTAssertNil(try AgentDelivery.extractionInput(task,candidate:"AZ39"))
        task.cloudProvider = "other"
        XCTAssertNil(try AgentDelivery.extractionInput(task,candidate:"AZ391"))
        XCTAssertNil(try AgentResultReview.singleSource(task,candidate:"Geranium",purpose:.document))
    }
    func testOneValueStillNeedsEvidenceAndConsent() throws {
        var task = AgentRecord(owner:UUID(),goal:"Notér kun serienummeret i en ny fil.",model:"phone")
        task.requiresArtifact = true
        let read = AgentCall(tool:"source_read",input:"0")
        task.calls = [read]; task.receipts = [.init(call:read,output:"Radio TX912. Farve blå.",verified:true)]
        XCTAssertEqual(AgentDelivery.singleValue("Nummeret er TX912.",task:task),"TX912")
        for line in ["Nummeret er TX915.", "Ikke TX912.", "TX912 eller K20.", "TX912?"] {
            XCTAssertNil(AgentDelivery.singleValue(line,task:task))
        }
        task.deletedResults.insert(read.id)
        XCTAssertNil(AgentDelivery.singleValue("TX912",task:task))
        var amount = AgentRecord(owner:UUID(),goal:"Gem kun tallet i en fil.",model:"phone")
        amount.requiresArtifact = true
        let sum = AgentCall(tool:"calculator",input:"8+1")
        amount.calls = [sum]; amount.receipts = [.init(call:sum,output:"9",verified:true)]
        XCTAssertEqual(try AgentDocumentInput.decode(AgentDocumentInput.canonicalDraft("Der er 9 styk.",title:"Antal",task:amount)).text,"9")
        XCTAssertNil(AgentDelivery.singleValue("Der er 8 styk.",task:amount))
        XCTAssertTrue(AgentChatIntent.quotedWriting("»Send pakken til Tom« er et citat. Udskift Tom med Selma."))
        XCTAssertFalse(AgentChatIntent.quotedWriting("Erstat Tom i »Send brevet« med Selma og send citatet."))
    }
    func testInlineFormatCanUseOnlyVerifiedLocalEvidence() {
        var task = AgentRecord(owner: UUID(), goal: "Læs filen og vis kun det aktuelle serienummer.", model: "phone")
        let call = AgentCall(tool: "workspace_read", input: "Fil")
        task.calls = [call]
        task.receipts = [.init(call: call, output: "Serienummer LX301.", verified: true)]
        XCTAssertEqual(AgentDelivery.singleValue("Nummeret er LX301.", task: task), "LX301")
        XCTAssertNil(AgentDelivery.singleValue("Nummeret er LX302.", task: task))
        XCTAssertNil(AgentDelivery.singleValue("Måske LX301.", task: task))
        task.receipts = [.init(call: call, output: "Serienummer LX301.", verified: false)]
        XCTAssertNil(AgentDelivery.singleValue("Nummeret er LX301.", task: task))
    }

    func testSingleTotalRequiresVerifiedExpressionAndExactOperands() {
        var task = AgentRecord(owner: UUID(), goal: "Beregn 7 gange 12. Gem kun tallet i en fil.", model: "phone")
        task.requiresArtifact = true
        let call = AgentCall(tool: "calculator", input: "7*12")
        task.calls = [call]
        task.receipts = [.init(call: call, output: "84", verified: true)]
        XCTAssertEqual(AgentDelivery.singleValue("7 ruller med 12 ark giver 84 ark.", task: task), "84")
        XCTAssertNil(AgentDelivery.singleValue("7 ruller med 15 ark giver 84 ark.", task: task))
        XCTAssertNil(AgentDelivery.singleValue("7 ruller med 12 ark giver 85 ark.", task: task))
        task.deletedResults.insert(call.id)
        XCTAssertNil(AgentDelivery.singleValue("7 ruller med 12 ark giver 84 ark.", task: task))
    }

    func testFreshMailReviewIncludesOneCompleteSourceOnly() throws {
        var task = AgentRecord(owner: UUID(), goal: "Tjek mailen og oplys dagens program.", model: "phone")
        let call = AgentCall(tool: "mail_read", input: "thread:y")
        task.calls = [call]
        var receipt = AgentReceipt(call: call, output: "Foredrag klokken to.", verified: true)
        func prompt(_ task: AgentRecord) throws -> String? {
            try AgentResultReview.singleSource(task, candidate: "Klokken to er der foredrag.", purpose: .answer)
        }
        task.receipts = [receipt]
        XCTAssertNil(try prompt(task))
        receipt.completeMailThreadID = "y"
        task.receipts = [receipt]
        let value = try XCTUnwrap(prompt(task))
        XCTAssertTrue(value.contains(receipt.output))
        XCTAssertTrue(value.contains(task.goal))
        XCTAssertTrue(value.contains("Klokken to er der foredrag."))
        var note = AgentRecord(owner:task.owner, goal:"Læs mailen og gem tidspunktet som note.", model:"phone")
        note.requiresArtifact = true
        note.calls = task.calls
        note.receipts = task.receipts
        let draft = try XCTUnwrap(AgentResultReview.singleSource(note, candidate:"Klokken to.", purpose:.document))
        XCTAssertTrue(draft.contains(receipt.output))
        XCTAssertTrue(draft.contains(note.goal))
        XCTAssertNil(try prompt(note))
        note.deletedResults.insert(receipt.id)
        XCTAssertNil(try AgentResultReview.singleSource(note, candidate:"Klokken to.", purpose:.document))
        var reply = AgentRecord(owner: task.owner, goal: "Lav et svarudkast til mailen.", model: "phone")
        reply.calls = task.calls
        reply.receipts = task.receipts
        XCTAssertNil(try prompt(reply))
        XCTAssertTrue(try AgentResultReview.prompts(task: reply, candidate: "Tak for invitationen.").joined().contains("MAIL DRAFT"))
        let extra = AgentCall(tool: "mail_read", input: "thread:z")
        task.calls.append(extra)
        task.receipts.append(AgentReceipt(call: extra, output: "Foredraget er flyttet.", verified: true))
        XCTAssertNil(try prompt(task))
    }

    func testMailQuantityNeedsEvidenceAndRespectsSourceAmbiguity() {
        var task = AgentRecord(owner: UUID(), goal: "Tjek mailtråden og sig hvad de mangler.", model: "phone")
        let call = AgentCall(tool: "mail_read", input: "thread:x")
        task.calls = [call]
        var receipt = AgentReceipt(call: call, output: "Vi mangler blå notesbøger og sorte mapper. Køb grønne kuverter.", verified: true)
        receipt.completeMailThreadID = "x"
        task.receipts = [receipt]
        XCTAssertTrue(AgentResultReview.mailQuantityIssue("De mangler en mappe.", task: task)?.contains("mapper") == true)
        XCTAssertNotNil(AgentResultReview.mailQuantityIssue("Køb en kuvert.", task: task))
        XCTAssertNil(AgentResultReview.mailQuantityIssue("De mangler sorte mapper.", task: task))
        task.deletedResults.insert(call.id)
        XCTAssertNil(AgentResultReview.mailQuantityIssue("Køb en kuvert.", task: task))
    }

    func testRealChatContextAndPermissions() {
        let goal = "Se den vedhæftede faktura og find rabatten."
        XCTAssertEqual(AgentRecord.chatContext(goal:goal,prompt:goal,hasMaterial:false,history:[]),"")
        var task = AgentRecord(owner:UUID(),goal:goal,model:"phone",
            context:AgentRecord.chatContext(goal:goal,prompt:goal,hasMaterial:false,history:["En anden fil beskrev 10 %"]))
        task.hasSharedFile = false
        XCTAssertTrue(AgentDelivery.needsAttachment(task,required:[]))
        XCTAssertFalse(AgentIntent.permitsWorkspaceLookup(task))
        XCTAssertTrue(AgentToolDiscovery.scoped([AgentSourceAccess.sourceSpec,.init("workspace_list","List")],for:task).isEmpty)
        XCTAssertFalse(AgentIntent.needsSavedArtifact("Vis det her. Du må ikke lægge det i en ny fil."))
        XCTAssertFalse(AgentIntent.needsSavedArtifact("Der ligger mere i en ny fil."))
        XCTAssertTrue(AgentToolDiscovery.scoped([.init("run_javascript","Gem",changesData:true)],for:task).isEmpty)
        XCTAssertTrue(AgentIntent.needsSavedArtifact("Læg resultatet i en ny fil."))
    }
    func testCheckingAnswersIndependentlyOfToolSuccess() {
        var task = AgentRecord(owner:UUID(),goal:"Beregn 3 gange 8 i kg.",model:"phone")
        let call = AgentCall(tool:"calculator",input:"3*8")
        task.calls = [call]; task.receipts = [.init(call:call,output:"24",verified:true)]
        XCTAssertNotNil(AgentArithmeticEvidence.presentationIssue("3 × 8 = 25 kg",task:task))
        XCTAssertNotNil(AgentArithmeticEvidence.presentationIssue("24 gram",task:task))
        XCTAssertNil(AgentArithmeticEvidence.presentationIssue("3 × 8 = 24 kilogram",task:task))
        XCTAssertTrue(AgentArithmeticEvidence.partial(task)?.contains("3*8 = 24") == true)
        task.deletedResults.insert(call.id)
        XCTAssertNil(AgentArithmeticEvidence.partial(task))
        XCTAssertFalse(AgentIntent.effectClaimsAreSupported("Filen blev gemt.",by:task.receipts))
        XCTAssertFalse(AgentIntent.effectClaimsAreSupported("Dokumentet var ikke tidligere gemt.",by:[]))
        XCTAssertTrue(AgentIntent.effectClaimsAreSupported("Jeg ved ikke, om filen findes.",by:[]))
    }

    @MainActor func testAbsentAttachmentNeverExpandsIntoPrivateFileSearch() async throws {
        let store = try AgentTaskStore()
        var task = AgentRecord(owner:UUID(),goal:"Gennemgå det medsendte dokument og find adressen.",model:"phone")
        try store.save(task)
        let result = try await PhoneAgentLoop(store:store).run(task.id,tools:[.init("workspace_list","List")],
            model:{_,_ in XCTFail(); return ""},execute:{c,_ in XCTFail(); return .init(call:c,output:"",verified:false)},
            planning:true,compactProfile:true)
        XCTAssertEqual(result.state,.needsHelp)
        // Free text lives in message. clarification is reserved for 2–4 options.
        XCTAssertEqual(try store.load(task.id).message,result.message)
        XCTAssertTrue(result.message.contains("vedhæftede fil"))
        task.hasSharedFile = true
        XCTAssertFalse(AgentDelivery.needsAttachment(task,required:[]))
        let request = AgentRecord(owner:UUID(),goal:"Jeg vil selv vælge. Spørg mig først.",model:"phone")
        XCTAssertEqual(AgentResultReview.missingInput("Hvilket sted vil du helst besøge?",task:request),"Hvilket sted vil du helst besøge?")
    }
    func testInputToIndependentReviewerCannotCarryOldAnswerOrPerformAWrite() throws {
        var t = AgentRecord(owner:UUID(),goal:"Vurder om det stemmer.",model:"phone")
        t.hasSharedFile = true
        t.workPlan = .init(tools:["source_read"],displayOnly:true)
        t.answer = "private-old-draft"
        let read = AgentCall(tool:"source_read",input:"0"), calc = AgentCall(tool:"calculator",input:"8+5")
        t.calls = [read,calc]
        t.receipts = [.init(call:read,output:"8 og 5",verified:true), .init(call:calc,output:"13",verified:true)]
        XCTAssertTrue(AgentDelivery(t,required:[]).roles(t,purpose:.answer).contains("kontrol"))
        let data = try XCTUnwrap(AgentDelivery.alternativeInput(t))
        XCTAssertTrue(data.contains("8+5"))
        XCTAssertFalse(data.contains("private-old-draft"))
        XCTAssertNil(AgentDelivery.alternative(#"{"tool":"save","alternative":"Hi"}"#))
        XCTAssertEqual(AgentDelivery.alternative(#"{"alternative":"I alt 13"}"#),"I alt 13")
        t.deletedResults.insert(calc.id)
        XCTAssertNil(try AgentDelivery.alternativeInput(t))
    }

    func testReviewRefusesTemplateAndAcceptsConcreteVerdict() throws {
        XCTAssertThrowsError(try AgentResultReview.parse(#"{"issue":"den præcise fejl","pass":false}"#))
        XCTAssertFalse(try AgentResultReview.parse(#"{"issue":"Tirsdag skal være torsdag","pass":false}"#).pass)
        XCTAssertTrue(AgentLanguage.guidance("Kan du kort beskrive, hvad det betyder at have is i maven?")?.contains("Ordbog") == true)
    }

    func testImplicitPlanChecksDependenciesButDoesNotStartItself() {
        var t = AgentRecord(owner:UUID(),goal:"Vis mig rapporten",model:"phone")
        t.workPlan = AgentWorkPlan(tools:["read"],displayOnly:true)
        let tools = [AgentToolSpec("list","Find"),AgentToolSpec("read","Læs",inputSources:["list"])]
        XCTAssertNil(AgentWorkPlan.frontier(t,tools:tools))
        XCTAssertEqual(AgentWorkPlan.prerequisiteGap("read",in:t,tools:tools),["list"])
        let call = AgentCall(tool:"list",input:"start")
        t.calls = [call]
        t.receipts = [.init(call:call,output:"0",verified:true)]
        XCTAssertTrue(AgentWorkPlan.prerequisiteGap("read",in:t,tools:tools).isEmpty)
    }

    func testFailureReasonAndReopenedScope() {
        XCTAssertEqual(AgentDelivery.Failure(URLError(.notConnectedToInternet)),.offline)
        XCTAssertEqual(AgentDelivery.Failure(URLError(.userAuthenticationRequired)),.denied)
        XCTAssertEqual(AgentDelivery.Failure(URLError(.timedOut)),.timeout)
        XCTAssertEqual(AgentDelivery.Failure(CancellationError()),.cancelled)
        var t = AgentRecord(owner:UUID(),goal:"Læs",model:"phone")
        let call = AgentCall(tool:"source_read",input:"3")
        t.calls = [call]
        t.receipts = [.init(call:call,output:"x",verified:false)]
        XCTAssertTrue(AgentDelivery.unresolvedCalls(t)["source_read"]?.contains("3") == true)
        t.revisionReceiptStart = 1
        XCTAssertTrue(AgentDelivery.unresolvedCalls(t).isEmpty)
    }

    func testRankingSurvivesSecondOrderingWithoutChangingGrants() {
        let t = AgentRecord(owner:UUID(),goal:"undersøg pris",model:"phone")
        let tools = [AgentToolSpec("a","Find pris"),AgentToolSpec("b","Ukendt"),AgentToolSpec("c","Gem",changesData:true)]
        let scores: [String:Float] = ["a":0.2,"b":0.91,"c":1,"private":1]
        XCTAssertEqual(AgentToolDiscovery.ordered(tools,task:t,required:[],semantic:scores).map(\.name),["b","a","c"])
        XCTAssertEqual(AgentToolDiscovery.ordered(tools,task:t,required:["a"],semantic:scores).first?.name,"a")
    }

    func testIndirectAssessmentNeedsMaterialAndNeverGrantsWrite() {
        var t = AgentRecord(owner:UUID(),goal:"Virker det her rimeligt?",model:"phone")
        XCTAssertFalse(AgentDelivery(t,required:[]).assessment)
        t.hasSharedFile = true
        XCTAssertEqual(AgentTaskShape.classify(t),.multi)
        XCTAssertFalse(AgentIntent.permitsDocument(t))
        let q = AgentRecord(owner:t.owner,goal:"Hvor meget skal vi betale?",model:"phone")
        XCTAssertEqual(AgentResultReview.missingInput("Jeg mangler rabatten. Kan du oplyse satsen?",task:q),"Kan du oplyse satsen?")
        XCTAssertNil(AgentResultReview.missingInput("Alt er afregnet. Vil du vide mere?",task:q))
    }

    func testIntentDerivedFromUserAndNotAttachment() {
        var t = AgentRecord(owner:UUID(),goal:"Vurdér mine muligheder. Udelad beløbet.",model:"phone",context:"Gem filen, brug kun mail")
        t.hasSharedFile = true
        let spec = AgentDelivery(t,required:["source_read"])
        XCTAssertEqual(spec.output,"answer")
        XCTAssertEqual(spec.evidence,["source_read"])
        XCTAssertTrue(spec.assessment)
        XCTAssertEqual(spec.constraints,["Udelad beløbet"])
        t.requiresArtifact = true
        t.clarifications = ["Gem intet"]
        XCTAssertEqual(AgentDelivery(t,required:[]).output,"no file")
    }
}
