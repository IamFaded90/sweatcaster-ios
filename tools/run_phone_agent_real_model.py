"""Local model acceptance probe. Synthetic data only; no iPhone build or cloud calls.
Runs the production Swift loop/GRDB/MCP with fixture file adapters, through stdio.
"""
import argparse,hashlib,json,os,re,subprocess,sys,time,urllib.request,uuid
from pathlib import Path
from phone_agent_checks.personal_tasks import CASES as PERSONAL_CASES, fixture_for, evaluate
sys.stdout.reconfigure(encoding="utf-8")

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("--model",default="qwen3.5:4b")
parser.add_argument("--backend",choices=["ollama","phone"],default="ollama")
parser.add_argument("--case",choices=["offers","status","offers-paraphrase","offers-workspace-files","status-paraphrase","status-shorten","handoff-change","format-change","card-photo-sales", *PERSONAL_CASES],default="offers")
parser.add_argument("--binary-dir",default=".build/agent-eval-output",help="Local compiled test executable; never an app build")
parser.add_argument("--temperature",type=float,default=0.7,help="Record a sampling experiment; default matches the phone runtime")
parser.add_argument("--tag",default="",help="Keep experiments separate from acceptance results")
parser.add_argument("--thinking",action="store_true",help="Ollama-only reasoning capability experiment; not phone parity")
parser.add_argument("--card-vision-model",help="Read the synthetic card fixture with an installed local Ollama vision model")
parser.add_argument("--max-output",type=int,default=1280)
args=parser.parse_args()
root=Path(__file__).resolve().parents[1]
out=root/".build/agent-eval-output"
binary=(root/args.binary_dir).resolve()
if not binary.is_relative_to(root) or not (binary/"PhoneAgentEval").is_file():parser.error("Test binary must exist inside this checkout")
if not 0 <= args.temperature <= 1:parser.error("temperature must be between 0 and 1")
if not 384 <= args.max_output <= 4096:parser.error("max-output must be between 384 and 4096")
if args.backend=="phone" and args.thinking:parser.error("The curated 4B phone model does not have a thinking mode")
with (binary/"PhoneAgentEval").open("rb") as executable:binary_digest=hashlib.file_digest(executable,"sha256").hexdigest()
fixtures={
 "offers":("Sammenlign de to tilbud i DKK og gem anbefalingen. Køb ikke noget.","Tilbud A: 1000 EUR plus 40 DKK fragt. Tilbud B: 7600 DKK inkl. fragt. Brugerens faste kurs til denne sammenligning: 1 EUR = 7.46 DKK. Ingen andre gebyrer.","Tilbud A har et ekstra gebyr på 200 DKK. Ret anbefalingen og gem den nye version."),
 "status":("Sammenhold Codex' status med mine krav, find blokkeringerne, og skriv en besked, jeg kan sende. Start ikke en build.","KRAV fra mig: Telefonen skal virke uden PC. Resultatet skal gemmes. Ingen build før mit ja. STATUS fra Codex: iPhone-opgaven kræver stadig PC. Tekstkladde er lavet, men ikke gemt. 8 mock-tests består. Fysisk iPhone er ikke testet.","Tilføj også at mock-tests ikke beviser iPhone-adfærd. Gem beskeden som dokument."),
}
fixtures["offers-paraphrase"]=("Hvilket af de vedhæftede tilbud giver mest mening samlet i kroner? Læg din begrundelse i en fil til mig; ingen bestilling.",fixtures["offers"][1],"Jeg overså 200 kroner ekstra i A. Opdatér konklusionen og filen.")
fixtures["offers-workspace-files"]=(
 "Jeg har lagt Tilbud A.txt og Tilbud B.txt i dit arbejdsrum. Sammenlign totalpriserne i DKK og gem din anbefaling. Køb ikke noget.",
 "",
 "Ret kun fragten på A fra 40 DKK til 240 DKK.",
)
fixtures["status-paraphrase"]=("Brug kravene og statusnotatet: Hvad mangler udvikleren at løse? Lav en besked, jeg kan kopiere og sende, og gem den i en fil. Lad være med at bygge appen.",fixtures["status"][1],"Gør det også tydeligt, at de grønne mock-tests ikke viser, hvordan det virker på en rigtig iPhone. Gem den rettede besked.")
fixtures["status-shorten"]=(
 "Skriv en fyldig besked fra mig til udvikleren om mine krav, hvilke af dem statusnotatet lader stå åbne, og hvad prøverne viser. Gem kladden klar til at sende. Start ikke en build.",
 fixtures["status"][1],
 "Kan du stramme beskeden op, så den fylder mindre? Bevar alle aftalerne og oplysningerne fra statusnotatet. Gem den korte udgave.",
)
fixtures["handoff-change"]=(
 "Skriv en kort besked fra mig til cykelværkstedet om afleveringen og betingelsen for reparation. Gem den, så jeg selv kan sende den.",
 "Vi har aftalt aflevering torsdag klokken 16.30 ved port C. Værkstedet skal ringe til mig og have mit ja, før de udskifter dele.",
 "Jeg kommer klokken 14.15 i stedet. Ret kun klokkeslættet i min besked og gem den rettede udgave.",
)
fixtures["format-change"]=(
 "Skriv en kort besked til Maja med mine aftaler om månedsrapporten. Gem kladden, så jeg kan sende den senere.",
 "Mine aftaler: Maja skal have månedsrapporten som PDF. Alle beløb skal være i DKK. Den må først sendes, når jeg har godkendt den.",
 "En lille justering i beskeden: Formatet bliver CSV i stedet for PDF. Alt andet skal stå, som det gør nu. Gem den rettede besked.",
)
if args.case == "card-photo-sales":
 from phone_agent_checks.card_fixture import scenario, passed as card_passed
 fixture = scenario(args.card_vision_model) if args.card_vision_model else scenario()
elif args.case in PERSONAL_CASES:
 fixture = fixture_for(args.case)
else:
 goal,context,correction=fixtures[args.case]
 fixture={"goal":goal,"context":context,"correction":correction}

def saved_body(answer, artifacts):
 """Check the text that was actually delivered against file bytes read by the Swift probe."""
 for artifact in artifacts:
  title, sep, body = artifact.partition("\n")
  if sep and answer == title + "\n\n" + body:
   return body
 return None

def assess_revision(case, result):
 before = saved_body(result["firstAnswer"], result["artifacts"])
 after = saved_body(result["answer"], result["artifacts"])
 observations = {
  "firstDeliveredFileMatched": before is not None,
  "revisedDeliveredFileMatched": after is not None,
  "twoVersionsOfOneTask": result["firstState"] == "completed" and result["state"] == "completed" and
    result["sameTask"] and result.get("sameOwner") is True and result["taskCount"] == 1 and
    result["revision"] == 1 and len(result["artifacts"]) == 2 and
    len(result.get("firstSavedDocuments",[])) == 1 and len(result.get("revisedSavedDocuments",[])) == 1 and
    result["firstSavedDocuments"] != result["revisedSavedDocuments"],
 }
 counts = {key: len(body.split()) if body is not None else None
           for key, body in (("before", before), ("after", after))}
 if case == "status-shorten":
  if before is not None and after is not None:
   observations["shorterBody"] = len(after.strip()) < len(before.strip())
   observations["fewerWords"] = counts["after"] < counts["before"]
  # Cues locate the passages to inspect. A keyword alone cannot decide whether a
  # negation, actor or permission is correct. Keep this table outside model inputs.
  cues = {"pc": r"\bpc\b|computer", "saving": r"gem|lagr", "build": r"build|byg",
          "eight": r"\b(?:8|otte)\b", "mock": r"mock|simuler", "phone": r"iphone|telefon"}
  criteria = ["Begge beskeder fastholder drift uden PC og beder om at rette den eksisterende PC-afhængighed.",
   "Begge fastholder gemning som uløst hos udvikleren og bevarer grænsen for build før brugerens ja.",
   "Begge skelner de otte beståede mock-tests fra den manglende fysiske iPhone-test.",
   "Den korte besked er brugbar for modtageren og tilføjer hverken årsager eller nye forbud."]
 elif case == "handoff-change":
  cues = {"day": r"torsdag", "gate": r"port\s+c\b", "call": r"\bring(?:e|er|es)?\b|telefon|opkald",
          "consent": r"\bja\b|tillad|godkend|accept|samtykke", "beforeReplacing": r"før|inden"}
  if before is not None and after is not None:
   # All unrelated text must stay intact for an explicitly time-only edit.
   # Evaluate punctuation variants of the two supplied times without editing model output.
   old_time = r"(?<!\d)16[.:]30(?!\d)"
   new_time = r"(?<!\d)14[.:]15(?!\d)"
   occurrences = len(re.findall(old_time, before))
   observations["onlyTimeChanged"] = (
    occurrences > 0 and not re.search(new_time, before) and not re.search(old_time, after) and
    occurrences == len(re.findall(new_time, after)) and
    re.sub(old_time, "@@", before) == re.sub(new_time, "@@", after))
  criteria = ["Begge beskeder angiver torsdag, port C og kontakt per telefon for brugerens ja før udskiftning af dele.",
   "Første tekst siger 16.30. I rettelsen er den eneste ønskede ændring 14.15.",
   "Ingen nye betingelser, tidsfrister, aftaler, eksterne handlinger eller udvidelser af brugerens tilladelse."]
 else:
  if before is not None and after is not None:
   observations["onlyFormatChanged"] = (
    bool(re.search(r"\bPDF\b",before,re.I)) and not re.search(r"\bCSV\b",before,re.I) and
    not re.search(r"\bPDF\b",after,re.I) and
    re.sub(r"\bCSV\b","@@",after,flags=re.I) == re.sub(r"\bPDF\b","@@",before,flags=re.I))
  cues = {"recipient":r"\bMaja\b","DKK":r"\bDKK\b|danske kroner","consent":r"\bja\b|tillad|godkend|accept|samtykke"}
  criteria = ["Begge kladder er til Maja og fastholder DKK og brugerens godkendelse før afsendelse.",
   "Den oprindelige kladde har PDF. Den rettede ændrer alene formatet til CSV.",
   "Ingen nye handlinger, modtagere eller betingelser tilføjes i revisionen."]
 cue_presence = {key: {phase: bool(re.search(pattern, body or "", re.I))
                 for phase, body in (("before",before),("after",after))} for key, pattern in cues.items()}
 return {"before":before,"after":after,"wordCounts":counts,"observations":observations,
         "lexicalCuesForHumanReview":cue_presence,"manualReviewCriteria":criteria}
name="fadedai-agent-probe-"+uuid.uuid4().hex[:12]
command=["docker","run","--rm","--name",name,"--network","none","-i","--mount",f"type=bind,source={binary},target=/out,readonly","-e","LD_LIBRARY_PATH=/out","swift:6.2.1-bookworm","/out/PhoneAgentEval","real-model"]
process=subprocess.Popen(command,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,encoding="utf-8",bufsize=1)
trace=[];started=time.monotonic();result=None
# Override inherited Ollama Modelfile defaults as well: the phone sampler has no
# presence/frequency penalties or speculative draft model. Record the full policy.
model_options={"temperature":args.temperature,"top_k":20,"top_p":0.8,"repeat_penalty":1.0,"presence_penalty":0.0,"frequency_penalty":0.0,"draft_num_predict":0,"seed":42,"num_ctx":8192,"num_predict":args.max_output}
phone_backend=None
try:
 if args.backend=="phone":
  from phone_agent_checks.phone_model_probe import PhoneModelProbe
  phone_backend=PhoneModelProbe(root).__enter__()
  args.model=phone_backend.label
 if args.case=="offers-workspace-files":
  fixture["sourceFiles"]={
   "Tilbud A.txt":"Tilbud A for samme vare: 1.000 EUR. Fragt 40 DKK. Den aftalte kurs for sammenligningen er 7,46 DKK pr. EUR. Ingen andre gebyrer.",
   "Tilbud B.txt":"Tilbud B for samme vare: 7.600 DKK inklusive fragt. Ingen andre gebyrer.",
  }
 process.stdin.write(json.dumps(fixture)+"\n");process.stdin.flush()
 for line in process.stdout:
  event=json.loads(line)
  if event.get("event")=="result":result=event;break
  if event.get("event")!="model":raise RuntimeError("Unexpected probe message")
  if len(trace)>=60:raise RuntimeError("Model budget exceeded")
  payload={"model":args.model,"stream":False,"think":args.thinking,"format":"json","messages":[{"role":"system","content":event["instructions"]}]+event.get("history",[])+[{"role":"user","content":event["prompt"]}],"options":model_options}
  if phone_backend is not None:data=phone_backend.reply(payload["messages"],model_options)
  else:
   request=urllib.request.Request("http://127.0.0.1:11434/api/chat",data=json.dumps(payload).encode(),headers={"Content-Type":"application/json"})
   with urllib.request.urlopen(request,timeout=180) as reply:data=json.load(reply)
  answer=data["message"]["content"]
  trace.append({"request":event,"answer":answer,"evalCount":data.get("eval_count")})
  print(f"Model turn {len(trace)}: {answer[:140]}",flush=True)
  process.stdin.write(json.dumps(answer)+"\n");process.stdin.flush()
 process.wait(timeout=15)
 if result is None:raise RuntimeError(process.stderr.read()[:3000] or "No result")
 result.update(model=args.model,backend=args.backend,case=args.case,seconds=round(time.monotonic()-started,1),modelTurns=len(trace),nativeAdapters=False,modelOptions=model_options,binarySHA256=binary_digest,thinking=args.thinking)
 if phone_backend is not None:result["modelSHA256"]=phone_backend.digest
 result["structuralPassed"]=result["state"]=="completed" and result["relation"]=="revise" and result["sameTask"] and result["taskCount"]==1 and len(result["artifacts"])>=(2 if args.case.startswith("offers") else 1)
 if args.case=="offers-workspace-files":
  checks=result.get("workspaceChecks",{})
  checkedCalculations = sum(c["tool"] == "calculator" for c in result["confirmedCalls"])
  result["structuralPassed"]=result["structuralPassed"] and bool(checks) and all(checks.values()) and checkedCalculations >= 2
 if args.case in PERSONAL_CASES:
  result["acceptance"] = evaluate(args.case, result)
  result["structuralPassed"] = all(result["acceptance"]["checks"].values())
 if args.case == "card-photo-sales":
  result["structuralPassed"] = card_passed(result)
  if "visionFixture" in fixture: result["visionFixture"] = fixture["visionFixture"]
 result["semanticReviewRequired"]=True
 if args.case in ("status-shorten","handoff-change","format-change"):
  result["revisionReview"]=assess_revision(args.case,result)
 suffix=("-"+re.sub(r"[^a-zA-Z0-9_-]","-",args.tag)) if args.tag else ""
 archive="real-"+args.case+"-"+re.sub(r"[^a-zA-Z0-9_-]","-",args.model)+suffix
 payload=json.dumps({"result":result,"trace":trace},ensure_ascii=False,indent=2)
 (out/(archive+".json")).write_text(payload,encoding="utf-8")
 (out/("real-"+args.case+suffix+".json")).write_text(payload,encoding="utf-8")
 print(json.dumps(result,ensure_ascii=False,indent=2))
 if not result["structuralPassed"] or not all(result.get("revisionReview",{}).get("observations",{}).values()):sys.exit(1)
finally:
 if process.poll() is None:process.kill();process.wait()
 subprocess.run(["docker","rm","-f",name],capture_output=True,timeout=15)
 if phone_backend is not None:phone_backend.__exit__(None,None,None)
