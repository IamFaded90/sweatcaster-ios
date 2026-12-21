"""Read-only source contracts, not native test results."""
import json
from pathlib import Path
import sys
import re
from functools import lru_cache

root = Path(__file__).resolve().parents[1] / "EngineLab"
rows = []

@lru_cache(None)
def source(name):
    p = root / ("Lab"+name+".swift")
    if not p.exists():
        return ""
    return re.sub(r"(?m)^[ \t]*//.*$", "", p.read_text(encoding="utf-8-sig"))

def test(i, evidence, remaining, *parts, gap=False):
    assert i == len(rows)+1
    refs, missing = [], []
    for part in parts:
        name, *markers = part.split("|")
        s = source(name)
        loc = []
        for marker in markers:
            pos = s.find(marker)
            if pos == -1:
                missing.append(marker)
            else:
                loc.append(str(1+s.count("\n",0,pos)))
        refs.append("Lab"+name+".swift:"+",".join(dict.fromkeys(loc)))
    if missing:
        evidence += " · mangler " + ", ".join(missing)
    rows.append(dict(id=i,status="gap" if gap or missing else "source",
                     evidence=" + ".join(refs)+" · "+evidence,remaining=remaining))

catalog="Profile|LabRoutineCatalog(chat: chat)"
test(1,"Morgenpost viser et teksteksempel, ingen prøvekørsel påvist","Vis inddata og faktisk eksempelresultat uden konto",catalog,"RoutineCatalog|Morgenpost|Text(routine.example)",gap=True)
test(2,"Rutiner viser trinene før inaktiv lagring","Læs trin og annullér uden at oprette metode",catalog,"RoutineCatalog|ForEach(routine.steps|enabled: false|items.append(method)")
test(3,"Tjenester vises inden import","Sammenlign Morgenpost og Mødeforberedelse og kontrollér at intet login sker automatisk",catalog,"RoutineCatalog|routine.services.isEmpty|ForEach(routine.services|LabConnections(owner: chat.bot.id")
test(4,"Botvælger skifter aktiv ejer","Skift A-B-A og kontrollér usendt kladde","Navigation|ForEach(chat.directory.bots)|try $0.select(bot.id)","Directory|active = owner")
test(5,"Tråd vælges inden for ejerens tråde","Skift tråd og kontrollér isolation ved ens titler","Navigation|ForEach(matching)|try $0.select(chat.bot.id,thread:thread.id)","Directory|bots[i].threads.contains|bots[i].selected = thread")
test(6,"Computerpanel åbnes med bottens id","Par to bots og kontrollér at korrekt session åbnes","View|LabComputerView(owner: chat.bot.id)","ComputerView|LabComputerPairing.load(owner: owner)|Opdatér status")
test(7,"Ændring af viden går til aktuel bot","Ret et minde, prøv forældet version og forkert ejer","ProfileEditors|chat.changeFact(editing,text:text,scope:scope)","Chat|facts.contains(where:|reviseMemory(fact.id,owner:bot.id")
test(8,"Kun bekræftede trin indgår i redigerbar, inaktiv metode","Lær af to godkendte trin, afvis ubekræftet kilde og kontrollér at hemmeligheder udelades","BotWork|task.receipts.allSatisfy|task.receipts.compactMap","BotPanels|LabSkill.learned(from:source.task)|method.enabled = false|LabSkill.containsSecret")
test(9,"Planer kan køre lokalt eller minde brugeren, men ingen direkte kobling til gemt metode påvist","Planlæg en navngiven metode og kontrollér valg af kørested og adfærd efter genåbning","ProfileEditors|Kør automatisk på iPhone|LabReminders.schedule(plan,owner:owner)|chat.current == nil",gap=True)
test(10,"Udbydervalg hentes og gemmes pr. ejer","Gem to forskellige udbydere og genåbn hver bot","CloudView|LabCloud.configure(owner:owner,settings:choices)|LabCloud.settings(owner:owner)")
test(11,"Ruten følger PC-panelet, som viser valgt LocalAI-model og status. Ved lukning gendannes chatvalget.","Kontrollér model før, under og efter PC-kald.","ChatArtwork|selected: computerOpen","View|computerOpen: serverPanel != nil","Cloudroom|Kørested|Kontakter serveren")
test(12,"Kø åbner en kladde og chat sender ved tryk","Åbn kladde, gå tilbage og verificér at ingen besked sendes før eget tryk","ProfileEditors|Åbn kladde|chat.draft = item.text","View|chat.sendFromComposer()")
test(13,"Kø er ikke dokumentation for administration af beskedkanaler","Tilføj, deaktiver og slet ekstern beskedkanal pr. bot","ProfileEditors|Beskeder i kø",gap=True)
test(14,"Parret enheds adresse og identifikation vises","Kontrollér enhed efter parring, afbrydelse og glem","ComputerView|Label(pc.address|pc.id.prefix(8)|LabComputerPairing.load(owner: owner)")
test(15,"Skills administreres pr. bot","Slå én metode til og kontrollér anden bots valg","ProfileEditors|chat.bot.skills|Toggle(\"Aktiv\"|editBot(id) { $0.skills = items")
test(16,"Botliste indeholder portræt og rolle","Sammenlign to botters navne og ikke-tomme roller med VoiceOver","Navigation|ForEach(chat.directory.bots)|LabCompanion(look:bot.look|Text(bot.role)")
test(17,"Rum kan optage og fjerne bots og deres tråde","Fjern en bot og afprøv adgang til samme bilag","Rooms|room.bots.insert(bot.id)|room.bots.remove(bot.id)|room.threads.subtract|$0.bots.contains(owner)")
test(18,"Projektets videnssamling vedhæfter kun valgte læste tekstbilag","Vælg et bilag, prøv arkiveret og anden bots tråd og kontrollér afvisning","Navigation|record.owner == owner|record.readSharedFiles|entries.contains(where:|chat.attachment = file.text")
test(19,"Projekt grupperer tråde og bilag inden for ejeren","Opløs projekt efter genstart og kontrollér at originale bilag bevares","Directory|try editThread(thread)|removeProject|bot.threads[index].projectName = nil","Navigation|$0.projectName == name|ids.contains(record.conversationID")
test(20,"Gren bekræftes med filtreret kontekst til valgt svar","Forgren midt i tråd og kontrollér fravær af senere svar og værktøjsresultater","Chat|scoped[...index]|$0.receipts.isEmpty","View|review.text == chat.contextPreview(branch: branch)|chat.attachment = review.text")
test(21,"Ventende arbejde vises og åbnes uden at godkende","Åbn fra I dag og se præcis samme opgave i tråden","View|LabWorkScope.waiting.ordered|chat.openTask(item)|approvalCard(item")
test(22,"Dokument kan deles, ingen direkte dokumentvisning bekræftet","Åbn genereret dokument i appen og sammenlign tekst med gemt fil","View|chat.file(item,r.id)|ShareLink(\"Del dokument\"",gap=True)
test(23,"Ret opgave gælder hele opgaven, ingen markeret afsnitsredigering påvist","Ret andet af to ens afsnit og sammenlign øvrig tekst","View|Ret opgave|chat.revise = item.id",gap=True)
test(24,"Gamle og nye svar kan gennemgås","Kontrollér at tidligere svar kan kopieres uden overskrivning af kladde","View|item.previousAnswer|Sammenlign svarversioner|chat.draft = previous|chat.draft = item.answer")
test(25,"Foto og tale kan startes fra chat","Afvis derefter giv mikrofon- og kameratilladelse og fortsæt samme tråd","View|LabImageInput(camera:camera)|Stemmesamtale|talking = true")
test(26,"Kvittering vises, ingen direkte åbning af webkilde påvist","Tryk på verificeret kilde og kontrollér adressen samt ugyldig URL","View|LabReceiptView(output:r.output)|Text(verbatim:r.output)",gap=True)
test(27,"Redigerbar kladde overføres til tekstworkflow med kontrol af oprindelig kladde","Ret svar som kladde i workflow, annullér og gentag med ændret tråd","View|chat.draft = item.answer|LabWorkflowVersions(owner: request.owner|chat.draft == request.draft","WorkflowVersions|TextField(\"Tekst til workflowet\"")
test(28,"AppIntent åbner chat via Genveje","Start fra Genveje med lukket app og kontrollér kladde uden automatisk afsendelse","ChatShortcut|LabOpenDraft: AppIntent|openAppWhenRun = true|AppShortcut(intent: LabOpenDraft()","View|shortcutInbox.drafts.removeFirst()")
test(29,"Genvejsinput med forhåndsvisning findes, selvstændig delingsudvidelse ikke påvist","Del fra Safari til Test uden manuelt oprettet genvej","ChatShortcut|inbox.review = .init(text: text)|Føj til kladde","View|LabShareReview(item:",gap=True)
test(30,"iPhone markeres ved lokalt valg","Vælg lokal model med internet og PC slukket og kontrollér faktisk svar","ChatArtwork|action(\"iPhone\", selected: !remote","View|LabChatRoute(remote: chat.cloudLabel != nil|Auto · iPhone")
test(31,"Lytning og tale styrer reaktioner","Tal, afbryd og afspil med og uden reduceret bevægelse","View|if capturing { return .listening }|if speech.playing { return .speaking }|portrait(diameter:")
test(32,"Profil åbner karakterstudie og hukommelse","Åbn begge fra portrættet og skift bot","View|LabProfile(chat:chat)|Åbn profil","Profile|Karakterstudie|LabMemory(chat: chat)")
test(33,"Godkend og afvis er selvstændige kontroller","Brug kun VoiceOver, afvis og godkend hver sin handling uden gentaget udførelse","View|chat.approval.accept|chat.approval.reject|chat.refuse(item)|chat.send(resuming: item, approve: true)")
test(34,"Viser mulig lokal samtalehistorik, ikke den færdige prompt","Sammenlign udvalget med et lokalt kald og kontrollér trådskift","View|Vis samtalekontekst|contextPanel(review)","Chat|contextPreview(branch:|scoped.filter|ChatExchange.recent")
test(35,"Søgning omfatter titel, spørgsmål og svar inden for botten","Søg på ord i svaret, skift mellem arkiv og anden bot","Navigation|chat.ownerRows.filter|$0.answer.localizedCaseInsensitiveContains(search)|chat.title($0).localizedCaseInsensitiveContains(search)")
test(36,"Ændringer sendes til lager med omfang og versionskontrol","Ret varig viden, genstart og verificér at anden bot ikke kan genkalde den","ProfileEditors|chat.changeFact(editing,text:text,scope:scope)","Chat|reviseMemory(fact.id,owner:bot.id,text:text,scope:scope,expected:fact)")
assert len(rows) == 36
json.dump(rows,sys.stdout,ensure_ascii=True)
