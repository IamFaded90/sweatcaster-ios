"""Audit only source traces. Never claim these pass on a phone."""
import json
from pathlib import Path
root = Path(__file__).resolve().parents[1]
rows = []
def check(i, name, symbol, patterns, description, remaining, gap=False):
    file = name if '/' in name else 'EngineLab/Lab' + name + '.swift'
    p = root/file
    raw = p.read_text(encoding="utf-8-sig") if p.is_file() else ""
    missing = [s for s in patterns if s not in raw]
    if missing:
        description = "Ikke genfundet: " + ', '.join(missing)
    rows.append(dict(id=i,status="gap" if gap or missing else "source",
        evidence=f"{file}:{symbol} — {description}",remaining=remaining))
check(73,'View','receipts',['document_create','ShareLink("Del dokument"'],'Dokumentdeling findes, men ingen samlet vælger af leverancetype påvist.','Vælg tekst, billede og lyd fra samme opgave på telefonen.',True)
check(74,'View','Ret opgave',['chat.revise = item.id','Ret samme opgave'],'Redigering peger på opgavens id.','Ret én opgave og kontrollér efter genstart, at ingen anden blev ændret.')
check(75,'View','chat.file',['chat.file(item,r.id)','ShareLink("Del dokument",item:url)'],'Deling bruger dokumentets kvitterings-id.','Eksportér to revisioner og kontrollér filindhold og ejer.')
check(76,'ProfileEditors','LabPlans',['Tilføj påmindelse','LabReminders.schedule(plan,owner:owner)'],'Planer kan oprette en påmindelse. Direkte chatoprettelse ikke påvist.','Skriv en tidsbestemt påmindelse i chat og kontrollér planens tidspunkt.',True)
check(77,'Reminders','schedule',['requestAuthorization','UNCalendarNotificationTrigger','center.add(UNNotificationRequest'],'Lokale notifikationer med tilladelse og kalendertrigger.','Lås iPhone og kontrollér præcis én notifikation, gentag uden tilladelse.')
check(78,'ProfileEditors','LabPlans',['Åbn i ny tråd','plan.lastThread','select(owner,thread:thread)'],'Tidligere kørsel kan åbnes, men svar fra notifikation til oprindelig tråd er ikke vist.','Svar fra låst skærm efter skift af bot og kontrollér destinations-id.',True)
for i,service,label in [(79,'gmail','ny mail'),(80,'googlecalendar','kalenderaktivitet')]:
    check(i,'EventInbox','LabEventWatch',['.'+service,'Tjek '+label,'LabServices.eventIDs','Åbn kladde','phase == .active'],'Aktiv visning tilbyder kladde, ikke automatisk opgavestart.','Udløs '+label+' med appen lukket, genåbn og kontrollér dubletter og valgt konto.',True)
check(81,'Connections','SecureField',['text:$secret','LabServices.mcp(trim(endpoint),key:trim(secret)','LabServices.openAPI(trim(endpoint),key:trim(secret)','onChange(of:endpoint)'],'MCP og OpenAPI har nøgleinput, nulstillet ved ny adresse.','Skift tjeneste, roter testnøgle og kontrollér efter genstart.')
check(82,'WorkflowVersions','Gem version',['lab.workflowVersions.','JSONEncoder().encode(previous + [version])','saved = data'],'Versioner gemmes pr. bot.','Gem to versioner, genstart og skift bot.')
check(83,'WorkflowVersions','divergence',['a.divergence(from: b, input: input)','a.trace(input)','b.trace(input)'],'Begge tekstflows bruger samme input.','Sammenlign samme input med to valgte versioner.')
check(84,'TextWorkflow','divergence',['max(a.count,b.count)','i >= a.count || i >= b.count || a[i] != b[i]'],'Første forskellige eller manglende trin findes.','Afprøv forskellige længder og ens sluttekst efter forskelligt mellemtrin.')
check(85,'WorkflowVersions','purpose',['Navn eller formål','purpose: purpose','draft.append(op)'],'Manuel tekstautomation har formål og trin.','Gem og genåbn en dansk beskrivelse.')
check(86,'WorkflowVersions','trigger',['trigger: .manual','draft[i].rawValue'],'Trin vises, men gemt udløser vises ikke eksplicit sammen med handlingerne.','Kontrollér både udløser og handling for gemte workflows.',True)
check(87,'WorkflowVersions','sampleResult',['Prøvekør kladden lokalt','sampleResult = version.result(for: input)'],'Prøvekørsel med egen eksempeltekst.','Kør med flytilstand og kontrollér at kladden ikke sendes.')
for i,patterns,desc,test in [
(88,['Vælg kilde','Lokal · iPhone','Fjern · Docker'],'Kildevalg, ingen liste over tilsluttede testtelefoner.','Vælg en konkret fysisk testenhed.'),
(89,['Lokal · iPhone','Fjern · Docker'],'Kildernes placering fremgår eksplicit.','Verificér tydelig lokal og fjern mærkning også uden PC.'),
(90,['ProgressView(value: Double(results.count)','LabComputerScreen(owner: owner, pc: pc)'],'Manuel fremdrift og PC-session, ingen fjernmobil-session.','Følg en telefon fra start til afbrydelse.'),
(91,['PhotosPicker','Image(uiImage: frame)'],'Manuelt skærmbillede, ingen live mobiladapter.','Sammenhold fjernbillede og telefon efter rotation.'),
(92,['Text(checks[results.count])','results.append(value)'],'Næste manuelle kontrol vises i billedgennemgangen.','Bekræft og fortryd trin og kontrollér næste spørgsmål.'),
(93,['if revealed && phase == .active','privacySensitive()'],'Hele billedet skjules, selektiv maskering af følsomme mobilfelter mangler.','Skift app og kontrollér skærmbillede med syntetisk kode.')]:
    check(i,'ComputerView','LabDeviceReview',patterns,desc,test,i in (88,90,91,93))
check(94,'Profile','makeUIView',['WKWebView(frame:','view.load('],'Indlejret browser.','Åbn en testside og kontrollér navigation.')
check(95,'ComputerScreen','review.title',['Label(review.title','review.position += 1'],'Manuelt aktivt felt vises.','Kontrollér trin før og efter feltgodkendelse.')
check(96,'ComputerScreen','input',['LabComputerPairing.request(pc, owner: owner','input("click"','action: "screen"'],'Samme PC anvendes til skærm og input, men ingen påvist tilbagelevering til agent.','Overtag og genoptag med samme browser-session-id.',True)
check(97,'ComputerScreen','BrowserChecklist.save',['fields.map { $0.rawValue }','review.restore(checklistKey)','removeObject(forKey: storageKey)'],'Genbrugelig manuel liste over felttyper, ikke automatisk genafspilning.','Gem, genstart, tjek anden bot og slet.')
check(98,'ComputerScreen','BrowserChecklistEditor',['Jeg har kontrolleret feltet','review.fields[i].rawValue'],'Bruger gennemgår felttyper manuelt.','Kontrollér felter mod en testformular med skjulte værdier.')
check(99,'ComputerScreen','BrowserObservation',['observation.consume(token, digest: digest','Manuelt bekræftet'],'Ændret skærmbillede og brugerbekræftelse, ingen valideret serverkvittering.','Afprøv afvist og accepteret indsendelse med rigtig kvittering.',True)
for i,parts,detail,trial in [
(100,['app.screenshot()','shot.lifetime = .keepAlways'],'Gemmer skærmbilleder i XCTest.','Find billedet i resultatpakken.'),
(101,['control.tap()','recorded.append(step.joined'],'Registrerer udførte testtrin.','Kontrollér log mod faktisk tryk.'),
(102,['for pass in 1...2','app.launch()','app.terminate()'],'Starter rejsen to gange.','Kør to gennemløb med samme starttilstand.'),
(103,['LAB_REJSE','["Se","Tryk"]','allowed.contains'],'Danske testkommandoer med tilladte kontroller.','Kør dansk script og afvis ukendt kontrol.'),
(104,['steps.last?.first == "Se"','control.isHittable'],'Kræver synligt og trykbart slutmål.','Test skjult slutmål.'),
(105,['guard visible else','XCTFail("Første afvigelse ved "'],'Stopper ved første manglende kontrol.','Fjern anden kontrol og kontrollér fejlens trin-id.'),
(106,['recorded.append','pass == 1 ? steps : recorded.map','Udførte trin'],'Genafspiller registrerede scripttrin, ikke frie fingerbevægelser.','Sammenlign navn og rækkefølge i begge gennemløb.')]:
    check(i,'LabChecks/UITests/HomeAppearanceTests.swift','testDanishJourney',parts,detail,trial)
check(107,'LabChecks/compare_frames.py','compare',['ImageChops.difference','v > tolerance','getbbox()'],'Pixelafvigelse og område i referencepar.','Sammenlign native skærmbilleder ved normal og stor tekst.')
check(108,'TestProgress','LabFrameSample',['CADisplayLink(target: self','dt > 0.05','streaming && phase == .active'],'Valgfri måling af billedintervaller over 50 ms.','Kør -LabFrameMeter under streaming på fysisk iPhone og kontrollér log.')
assert [r['id'] for r in rows] == list(range(73,109))
print(json.dumps(rows,ensure_ascii=True))
