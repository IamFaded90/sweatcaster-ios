from pathlib import Path
import subprocess,sys,json,re,os
root=Path(__file__).resolve().parent
titles=dict(re.findall(r'^\| A(\d+) \| ([^|]+) \|', (root/'R10-108.md').read_text(encoding='utf-8-sig'),re.M))
rows=[]
for file in ['audit_01_36','audit_37_72','audit_73_108']:
 rows.extend(json.loads(subprocess.check_output([sys.executable,str(root/(file+'.py'))],cwd=root.parent,env=dict(os.environ,PYTHONUTF8='1'))))
rows.sort(key=lambda x:x['id'])
assert [r['id'] for r in rows]==list(range(1,109))
for r in rows:
 r['title']=titles[str(r['id'])]
 assert r['status'] in ['gap','source'] and r['remaining'] and r['evidence']
# R24 checks for changed slices. Never equate markers with device acceptance.
updates={
1:('RoutineCatalog','LabPreview.run|static func run','Lokal prøve med egne linjer og enkel sortering, uden AI.'),
9:('ProfileEditors','Planlæg en gemt metode|LabReminders.schedule','Metodekopi til lokal plan eller påmindelse.'),
13:('EventInbox','Tilføj kanal|Slet kanal|current.paused','Tilføj, sæt på pause eller fjern Gmail og kalender pr. bot. Begrænset til disse to tjenester.'),
22:('DeliveryView','documentIDs|working: text','Åbner tekstkopi af dokument.'),
23:('DeliveryView','TextEditor|replace(line: change.line','Linjeredigering. Eksportér inden lukning.'),
26:('DeliveryView','Link(destination: page.url)','Kontrolleret kilde-URL.'),
42:('ProfileEditors','Kør som lokalt tekstværktøj|skills.contains(skill)|chat.send()','Efter aktivering kan en gemt opskrift kaldes med felter på iPhone. Ingen scriptkørsel.'),
54:('Rooms','room.delivery(names: names)|ShareLink("Del tekst|reviewedNotes','Manuelt godkendte bidrag og noter i samlet tekst.'),
57:('Rooms','room.decisions|decisionSummary|latest[key] = line','Seneste valg og begrundelse pr. navngivet emne.'),
58:('Chat','reviewFirstTool|beforeFirstTool:|acceptedPlan != plan.id','Valgfri stop før første værktøj i tekstchat. Senere plantrin kan ændre sig.'),
60:('DeliveryView','Eksportér samlet som JSON|sources: sources','Tekstdokumenter, svar, uddrag og log.'),
64:('Rooms','Rolle i afleveringen|room.assignment(owner)|Medtag rolleopgave','Valgt rolle giver en særskilt opgave, som kan medtages i chatten.'),
68:('Chat','stopForRevision|await active.value|revise = saved.id','Tekstjob stoppes før revision af samme id. Kræver manuel afsendelse og ingen usikre handlinger.'),
69:('DeliveryView','manualTestLog: log|original: text|var checks = verification','Tekstkrav kontrolleres automatisk og eksporteres med før og efter samt valgfri log.'),
70:('DeliveryView','citations(in: item.answer)|Link(destination: source.url)','Entydig URL på samme linje som påstanden.'),
71:('DeliveryView','sourceSection(true)|sourceSection(false)','Skelner læste sider og søgeresultater.'),
73:('DeliveryView','Tekstfil|renderCard()|speak()','Tekst, billedkort eller oplæsning. Ingen lydfil.'),
76:('Chat','/mind |LabReminders.schedule','Chatkommando med klokkeslæt.'),
78:('Chat','func queueReply|origin == thread|LabQueued(text: text)','Nye påmindelser. Svar lægges i trådens kø.'),
79:('EventInbox','account.service == .gmail|LabServices.eventIDs|eventAccount: account.id','Antalsbaseret plan ved aktivitet og genåbning.'),
80:('EventInbox','account.service == .googlecalendar|LabServices.eventIDs|eventAccount: account.id','Kalender tælles ved aktivitet og genåbning.'),
86:('EventInbox','Tjek hvert minut|Planlæg lokal tjekliste','Udløser og valgfri lokal handling i kanalen.'),
88:('ComputerView','ForEach(devices|phoneStart','Godkendt Android-testenhed kræver særskilt bro.'),
90:('ComputerView','session.prefix|phoneFrame','Sessionsstatus i billedvisning.'),
91:('ComputerView','MaskedDeviceFrame(image: frame)|frame = next','Android-billede, endnu ingen fysisk enhed.'),
93:('ComputerView','MaskedDeviceFrame|protectedRows|maskProtocol','Android-rækker skjules før overførsel. Ingen automatisk genkendelse af følsom tekst.')}
for number,(name,markers,description) in updates.items():
 path=root.parent/'EngineLab'/('Lab'+name+'.swift')
 body=path.read_text(encoding='utf-8-sig')
 hits=[body.index(m) for m in markers.split('|')]
 row=rows[number-1]
 row['evidence']=path.name+':'+','.join(str(1+body[:pos].count(chr(10))) for pos in hits)+' · '+description
 if number not in (93,):row['status']='source'
n=sum(r['status']=='source' for r in rows)
print(n,108-n)
report=f'# R24 · {n} med kodebelæg · {108-n} med huller\n\n0 af 108 fysisk bekræftet i denne runde. Kildekontrol alene er ikke en godkendelse.\n'
for r in rows:
 report+=f"\n## A{r['id']} · {r['title']} · "+('Hul' if r['status']=='gap' else 'Kodebelæg')+f"\n\n{r['evidence']}\n\nNæste prøve · {r['remaining']}\n"
(root/'R24-108.md').write_text(report,encoding='utf8')
(root/'R24-108.json').write_text(json.dumps(rows,ensure_ascii=False),encoding='utf8')
