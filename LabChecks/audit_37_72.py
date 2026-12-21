"""Read-only, source-level audit. A match is never a device pass."""
from pathlib import Path
import json
import sys

root = Path(__file__).resolve().parents[1]
rows = []
def check(number, details, remaining, *probes, gap=False):
    evidence, absent = [], []
    for probe in probes:
        name, *markers = probe.split("|")
        folder = "EngineLab" if name.startswith("Lab") else "Dependencies/PhoneAgentCore/Sources/PhoneAgentCore"
        path = root / folder / (name + ".swift")
        lines = path.read_text(encoding="utf-8-sig").splitlines() if path.is_file() else []
        for marker in markers:
            line = next((i for i, t in enumerate(lines, 1)
                         if not t.lstrip().startswith("//") and marker in t), None)
            if line:
                evidence.append(f"{path.name}:{line} {marker}")
            else:
                absent.append(f"{path.name}:{marker}")
    status = "gap" if gap or absent else "source"
    if absent:
        details = "Kan ikke bekræftes. Mangler " + ", ".join(absent)
    rows.append(dict(id=number, status=status, evidence=" · ".join(evidence + [details]), remaining=remaining))

check(37,"Valgt bot ejer nye opgaver.","Skift bot, start en opgave og kontrollér isoleret historik.","LabSession|directory.active|AgentRecord(owner:owner|store.tasks(owner:owner)")
check(38,"Dagligt kaldloft, ikke beløbsloft.","Sæt loft til ét og kontrollér ingen ekstra netkald ved andet forsøg.","LabCloud|guard state.usage.attempts < state.settings.dailyCalls|throw LabCloudFailure.budget|state.usage.attempts += 1")
check(39,"Ventestatus og forklaring på opgavekort.","Åbn en afventende opgave og kontrollér forklaringen før godkendelse.","LabCharacterWork|Text(item.message)|item.pending|Gennemgå","LabView|Afventer din godkendelse")
check(40,"Start eller genoptag eksisterende skrivebord.","Afbryd forbindelsen og genåbn samme skrivebord med en markørfil.",'LabComputerView|info.existing|Genoptag det oprindelige|send("start")')
check(41,"Botfiler og konti findes i separate visninger.","Sammenlign fil- og kontolister for to bots efter genåbning.","LabComputerView|Botfiler på PC|file.name","LabConnections|LabServices.accounts(owner)|saved(row)")
check(42,"Gemt metode er inaktiv. Intet påvist eksekverbart værktøj fra resultat.","Gem en metode, genåbn og kontrollér om den kan kaldes som værktøj.","LabView|LabSkill.learned(from:item)","LabBotPanels|method.enabled = false|bot.skills = methods",gap=True)
check(43,"Viser plan og trin fra opgaven.","Sammenlign værktøjsrækkefølgen med den gemte plan.","LabCharacterWork|item.workPlan|ForEach(plan.tools.indices|stepTitle(plan.tools[index])")
check(44,"Modtager kan folde godkendt uddrag ud.","Fold ud og kontrollér at kun valgt uddrag og spørgsmål er delt.",'LabView|LabHandoffCard(chat:','LabBotPanels|DisclosureGroup("Læs uddraget")|packet.excerpt')
check(45,"Arbejdsvisning åbner tråden med resultat.","Åbn en gammel opgave i en anden tråd og kontrollér det konkrete svar.","LabCharacterWork|Åbn tråden|action: open","LabView|item.answer|LabReceiptView(output:r.output)")
check(46,"MCP kan hentes og tilsluttes som læseværktøj.","Tilslut en testserver og afvis et ikke-læsbart værktøj.","LabConnections|case .mcp:|LabServices.mcp","LabServices|LabMCP.catalog|!tools.isEmpty")
check(47,"Gemte instrukser fortolkes som felter.","Gem to felter, genåbn og kontrollér begge værdier i kladden.","LabProfileEditors|save(list)|LabRecipe(skill.instructions)|recipe.fill(values)","LabRecipe|fields|func fill")
check(48,"Afgrænset godkendelse før genoptagelse.","Afvis først, godkend derefter én gang og optæl opslag.","LabBotPanels|Godkend resterende opslag|chat.continueReads(review)|chat.readReview = nil")
check(49,"PC-overførsel forklares før afsendelse.","Vælg en fil og kontrollér teksten før afsendelse.","LabComputerView|Send opgaven og den valgte fil|Dette kan starte Docker")
check(50,"Bekræftelse eller annullering af PC-opgave.","Kontrollér at annullering giver nul job, bekræftelse ét.",'LabComputerView|confirmAction = action|confirmAction?()|role: .cancel) { confirmAction = nil')
check(51,"Annullering og jobresultat vises, deloutput ikke bevist.","Stop et job og kontrollér tilgængeligt output efter stop.",'LabComputerView|send("cancel"|job.result|Text(result)')
check(52,"Viser mulige modtagerbots og udelukker afsenderen.","Kontrollér deltagerliste med inaktiv modtager og to ens navne.",'LabBotPanels|$0.id != source.task.owner|Picker("Modtager"|ForEach(others)')
check(53,"Kø og overdragelse beviser ikke samtidig udførelse.","Start to jobs og dokumentér overlappende tidsstempler og separate statusser.","LabChat|LabQueued(text:text)","LabBotWork|thread.handoff = packet",gap=True)
check(54,"Kun uddrag, ingen samlet aflevering med tilskrevne bidrag påvist.","Få to bots til at bidrage og kontrollér navngivne dele i ét resultat.","LabBotWork|LabHandoff(source:task.id","LabBotPanels|packet.excerpt",gap=True)
check(55,"Plan kan tildeles daglig gentagelse.","Lad planen forfalde to gange og kontrollér højst én kørsel pr. periode.","LabProfileEditors|plan.daily|Planlæg lokalt","LabBotWork|plan.due|lastRun = now")
check(56,"Tid og lokal model fremgår af planen.","Sammenhold næste lokale klokkeslæt med visningen efter et døgnskift.","LabProfileEditors|plan.date.formatted|plan.localModel|Kør automatisk på iPhone")
check(57,"Registrering af seneste kørsel er ikke et beslutningsresumé.","Få en beslutning ændret og kontrollér at resuméet viser ny beslutning og årsag.","LabProfileEditors|plan.lastRun|plan.lastThread",gap=True)
check(58,"Plan vises, men ingen særskilt startspærre før første værktøj påvist.","Kontrollér at planen kan læses før første værktøjskald.","LabCharacterWork|Agentens arbejdsplan","PhoneAgentLoop|try await execute(call, task)",gap=True)
check(59,"Åbn PC-skrivebord fra visningen.","Åbn arbejdsvisningen og kontrollér at skærmen opdateres ved input.","LabComputerView|Overtag skrivebordet|LabComputerScreen(owner:","LabComputerScreen|Skrivebord i Docker")
check(60,"Dokumentdeling og kildesvar separat, ingen samlet kildepakke påvist.","Eksportér resultat og kontrollér fil, kildehenvisninger og tilknytning.","LabView|Del dokument|LabReceiptView(output:r.output)","LabReceiptTable|Se kildesvaret",gap=True)
check(61,"Gennemførte trin vises med kvitteringsstatus.","Sammenlign synlige trin med verificerede og slettede kvitteringer.","LabCharacterWork|Udførte trin|ForEach(item.receipts)|receipt.verified|item.deletedResults")
check(62,"Opskriften udfyldes med nye værdier i en kladde.","Udfyld samme metode to gange og kontrollér ingen tidligere værdier genbruges.","LabProfileEditors|values = [:]|recipe.fill(values)|chat.draft += result")
check(63,"Afgrænset genforsøg gemmes før gentagelse. Ingen generel garanti om eksterne handlinger.","Afbryd efter første læsning og kontrollér ingen gentagen skrivning eller godkendt læsning.","AgentWorkPlan|task.automaticReadRetry == nil|!spec.changesData|!task.receipts.contains(where:","PhoneAgentLoop|AgentWorkPlan.canRepeat|task.automaticReadRetry = call.id","LabBotPanels|Bekræftede opslag gentages ikke")
check(64,"Valg af bot påvist, særskilt rollevalg i arbejdsgruppen mangler.","Vælg to roller og kontrollér at de styrer arbejdsdelingen.","LabBotPanels|Vælg bot|ForEach(others)",gap=True)
check(65,"Spørgsmål og uddrag før godkendt overdragelse.","Kontrollér fravær af vedhæftninger og kontoadgang hos modtager.",'LabBotPanels|TextField("Uddrag"|TextField("Spørgsmål"|chat.share(source.task','LabBotWork|guard task.owner == active|guard bot.access.handoff')
check(66,"Kontrollerer beviser og plantrin. Selve fritekstkriteriet vises kun.","Prøv et besvaret trin med forkert resultat og kontrollér at fagligt kriterium ikke godkendes automatisk.","LabCharacterWork|plan.completionCheck","AgentRecord|var resultsChecked|!evidence.isEmpty|plan.done != plan.total")
check(67,"Historik pr. ejer og løbende trinstatus.","Lad en lang kørsel gå i baggrunden og kontrollér tråd og status ved retur.","LabSession|func records()|onChange:|store.tasks(owner:owner)","LabCharacterWork|verifiedPlanProgress")
check(68,"Kø er ikke dokumentation for aktiv rettelse under kørsel.","Ret en igangværende opgave og kontrollér at den oprindelige retning faktisk stoppes.","LabView|Læg tekst i kø","LabChat|LabQueued(text:text)",gap=True)
check(69,"Revidering er påvist, samlet ændrings- og testaflevering mangler.","Aflevér ændring med testlog og sammenlign versionerne.","LabSession|store.revise","LabView|Del dokument",gap=True)
check(70,"Kilde-URL gemmes uden påvist direkte link fra påstand.","Tryk på én påstand og kontrollér at den rigtige kilde åbnes.","LabWeb|result.sourceURLs","LabReceiptTable|Se kildesvaret",gap=True)
check(71,"Intern historik af opslag er ikke en brugerrettet liste over besøgte sider.","Åbn besøgshistorik og adskil søgeresultater fra faktisk læste sider.","LabWeb|let history = record.currentReceipts|web_read",gap=True)
check(72,"Manuel overtagelse af Docker-skrivebord. Automatisk loginpause ikke dokumenteret.","Overtag login på testkonto og kontrollér at input ikke gemmes i agenthistorik.","LabComputerView|Overtag skrivebordet","LabComputerScreen|Skrivebord i Docker|confirmEnter = true")
assert [r['id'] for r in rows] == list(range(37,73))
sys.stdout.write(json.dumps(rows,ensure_ascii=True))
