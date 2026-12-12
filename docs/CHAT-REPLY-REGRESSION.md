# Almindelig samtale og værktøjskald

## Aktuelle opslag og almindelig samtale

Den fælles Swift-beslutning i `AgentChatIntent` bruges af almindelig chat og
agentchat. Tydelig samtale går direkte til modellen. Et tydeligt spørgsmål om
aktuelle oplysninger bruger søgeforløbet. En kort vejrforespørgsel uden sted
spørger efter byen og bevarer den ønskede periode ved svaret. Blandede opgaver
og valgte bilag beholder agentens almindelige udførelse og adgangskontrol.

På den moderne PC-rute prøves et offentligt læsekald højst én ekstra gang,
hvis modellen svarer uden et gyldigt kald. En opgave om aktuelle oplysninger
i den fælles telefonmotor kræver en bekræftet webkvittering fra dens egen
revision. De lokale tests bruger fiktive kilder. Fysisk iPhone og et aktuelt
opslag gennem brugerens forbindelse afventer.

- Semantic Router gav mønstret med særskilte ruter og tilbagefald til den
  eksisterende beslutning ved tvivl. Produktkoden bruger Swift.
- ToolSandbox og Berkeley BFCL gav testmønstre for afklaring over to beskeder,
  uvedkommende værktøjsvalg og manglende belæg før et svar.
- `tools/compare_chat_routers.py` sammenligner udviklingskandidater på 12
  danske beskeder uden faktisk værktøjsudførelse. SetFit trænede sin
  klassifikationsdel på 40 andre eksempler og ramte 10/12. Den forvekslede
  en almen vejrforklaring med en afklaring og overså gemmekravet i en blandet
  opgave. FunctionGemma 270M ramte 0/12 i begge afprøvede kaldformater.
  Ingen af de to kandidater styrer produktchatten.

Lokal rettelse oven på build 143 på `codex/fadedai-abc-local-20261205`.
Ingen ændring er committet eller sendt til GitHub, og der er ikke bygget en iPhone-app.

## Konkrete fund og rettelser

- Den gamle PC-chat sendte værktøjsinstruktioner inde i brugerbeskeden. Den kørende container klippede brugerbeskeden til 800 tegn og blandede historik med instruktioner. Normal chat bruger nu den eksisterende parrede agent-chat med separate roller, den valgte PC-model og den eksisterende værktøjsløkken. Ingen automatisk providerskift.
- Ukendte eller fejlformaterede værktøjskald kan få ét nyt formatforsøg, når intet værktøj er udført. En udført eller usikker handling gentages ikke. Almindelig tekst udløser ikke værktøjer. Kendte enkeltfeltskald normaliseres og skal stadig igennem de samme adgangskontroller.
- Fejlbeskeder og rå værktøjskald bliver ikke brugt som tidligere assistantsvar. Eksisterende samtaler slettes ikke.
- Offentlig søgning tilbydes, når forbindelsen har den mulighed; ordlyden behøver ikke indeholde en bestemt kommando. Privatlivskontrollen af søgeord er bevaret. Dette er ikke dokumentation for vellykket live websøgning.
- Opgavekortet viser den aktuelle samtales opgave-ID og ejer, når en sådan findes. Det tager ikke bare den seneste opgave fra en anden samtale og kalder den iPhone-arbejde under PC-chat.
- Telefonens fælles opgavemotor bad ubetinget om den næste handling. Med den eksisterende 4B-model førte en hilsen til kildelæsning, og en anden hilsen til en uvedkommende beregning. Instruktionerne og den fælles prompt giver nu direkte samtale som afslutning uden værktøj, og en hilsen skal ikke genstarte en tidligere blokeret opgave. Den eksisterende journal, godkendelser, kvitteringer og ejerskab er bevaret.

## Lokal dokumentation og begrænsninger

- `tools/check_chat_reply.sh`: 26 Swift-tests bestået. Dækker almindelige svar, ét formatforsøg, ukendt værktøj, afbrydelse, ingen gentaget skrivning, historik, adgangsgrænser og hele PC-instruktioner.
- `tools/check_phone_agent.sh`: 137 eksisterende og udvidede Swift/GRDB/MCP-tests bestået. Første eksport af testprogrammet ramte et program i brug; en separat outputmappe blev brugt ved gentagelsen. En Windows-konsolfejl ved udskrift af Unicode ændrer ikke den gemte testlogs resultat. Dette er en testmotor til Linux, ikke en app-build.
- 11 ændrede app-/testfiler blev syntaksparset med Swift. Ingen SwiftUI/UIKit-typekontrol på Windows.
- Rigtig lokal Qwen 2.5 7B gav almindelige svar på hilsner via det eksisterende parrede endpoint. Den afsluttende prøve med de nye eksporterede Swift-instruktioner blev også kørt eksplicit på CPU, fordi GPU-ruten ramte dokumenteret CUDA-hukommelsesmangel. CPU-prøven ændrer ikke appens modelvalg eller indstillinger. Dansk sprogkvalitet er stadig ujævn. Nogle søgeforespørgsler gav blandet tekst og værktøjskald; live websøgning er derfor ikke markeret bestået.
- Rigtig lokal 4B-model: `hej` og `Godmorgen! Hvordan går det?` blev begge afsluttet i ét modeltrin, uden værktøjskald, gennem den samme Swift-opgavemotor. `hej` gav et almindeligt dansk svar; den anden hilsen indeholdt en kantet dansk formulering. Samtaleforløbet bestod; naturlig sprogkvalitet er ikke dermed fuldt godkendt. `tools/probe_phone_conversation.py` bruger fiktive data, lokalt modelarkiv og ingen eksterne værktøjer. Resultater og model-/programhash ligger i `.build/chat-reply-check/phone-conversation-after.json`. Det er ikke en fysisk iPhone-test.
- Stressprøven uden tilgængelig websøgning på den gamle motor nåede modelgrænsen. Den er ikke en bestået genoptagelsestest eller et bevis for fungerende søgning.

## iPhone-test, som stadig mangler

1. Med PC slukket: vælg en hentet telefonmodel og skriv `hej`, en anden hilsen og et almindeligt spørgsmål. Svaret skal handle om beskeden, uden uvedkommende filer, beregninger eller handlinger.
2. Skriv en ny hilsen i en samtale med en tidligere fejlet søgning. En gammel blokeret opgave må ikke genkøres eller erstatte svaret. Kontroller også efter genåbning.
3. Med PC forbundet: gentag de samme beskeder med den installerede Qwen-model. Kontroller, at PC og det valgte modelnavn bevares, og at telefonens gamle opgaver ikke vises som den aktuelle søgnings status.
4. Bed om aktuelle offentlige fund med to forskellige formuleringer. Der skal komme faktiske kildefund eller en præcis forklaring på den manglende adgang. Ingen opdigtede resultater, skjult cloud-fallback eller læk af fil-/maildata.
5. Afbryd under et værktøjskald. En efterfølgende besked må ikke genudføre en usikker skrivning. Kontroller sendefelt, modelvalg, indlæsning og tilbage-navigation på en rigtig telefon.

## Åbne projekter vurderet til den konkrete fejl

- [Qwen-Agent](https://github.com/QwenLM/Qwen-Agent): **reference, ikke installeret**. Apache-2.0. Officiel samtale- og tool-call-formatering for Qwen, også lokale modeltjenester. Størst værdi som modeltilpasset adapter og sammenligningsgrundlag; Python-runtime hører ikke hjemme i iPhone-appen.
- [llama.cpp function calling](https://github.com/ggml-org/llama.cpp/blob/master/docs/function-calling.md): **eksisterende motor; dokumentationen er reference til næste integration**. Den lokale GGUF-runtime bruger allerede llama.cpp. Native chat-/værktøjsskabeloner kan mindske vores afhængighed af hjemmelavet JSON, men dokumentation for llama-server er ikke bevis for den nuværende iOS-C-API-integration. Ingen runtime-opgradering er foretaget her.
- [OpenAI Agents SDK](https://github.com/openai/openai-agents-python): **reference**. MIT. Nyttige mønstre til agentløkken, historik og godkendelser. Ikke ChatGPTs produktkode eller model; skal ikke erstatte GRDB, MCP eller den fælles Swift-opgavemotor.
- [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm): **ikke tilføjet**. FadedAI har allerede en lokal modelruntime; at tilføje en anden løser ikke i sig selv opgave-/samtaleforvekslingen. Aktuel main har desuden API-ændringer, som kræver separat kompatibilitetskontrol.

Der er kun læst eksterne kilder; ingen ny tredjepartskode, konto eller server er tilføjet.

## Lokal fortsættelse efter #143

1. **Samtale til handling:** Sikre, selvstændige hilsner uden nye kilder springer klassifikation af den foregående opgave over. Opgavebeskeder og eksisterende kontrol af modeludbyder er uændret. 138 kerne-/MCP-tests bestod i den lokale Swift-container; 26 chat-tests bestod før rettelsen.
2. **Lokal modelfejl:** Hovedmodellens svarfejl pauser den samme opgave. Den viser, om kontrollerede delresultater er gemt. Genoptagelse beholdt den samme kvittering uden at gentage gennemført arbejde. 139 tests bestod.
3. **Præcise opfølgninger:** En entydig anmodning om at forkorte et leveret svar bruger den samme opgave og den eksisterende kontrol af tekstændringen. Blandede anmodninger og nye bilag bruger stadig normal klassifikation. 140 tests bestod.

4. **Ret under arbejdet:** Opgavedetaljen har et stop-og-ret-valg. Samme ID og udførte trins kvitteringer bevares. En uafklaret, mulig skrivning blokerer rettelsen. 141 lokale tests bestod; trykket i SwiftUI er ikke kørt.
5. **Sammenhæng over lange opgaver:** Den seneste verificerede kildeside prioriteres, selv om et efterfølgende opslag fejler. De nyeste belæg pakkes først og læses stadig i tidsorden. 142 lokale tests bestod.

Disse fem rettelser er FadedAIs egen kode, ikke fem integrerede GitHub-projekter.

Ingen af disse prøver er en fuld iPhone-kompilering eller fysisk telefonprøve. Ingen push eller ny IPA. Landsbyens kode er uændret.

## Direkte genbrug fra den aftalte GitHub-liste

1. **AgentRunKit:** [PromptTooLongRecovery.swift](https://github.com/Tom-Ryder/AgentRunKit/blob/a7ac823ca42d4ecff386a83c10a44a97bd391cdb/Sources/AgentRunKit/Core/AgentLoop/PromptTooLongRecovery.swift) er tilpasset til den lokale modelgrænse. Ét nyt modelforsøg med mindre kildedata, ingen automatisk skift af model eller gentagelse af værktøjer. Aktuelle krav bevares. 143 lokale tests bestod, inklusive succes og vedvarende fejl. [MIT-licens](AgentRunKit-LICENSE.txt).

2. **PocketPal AI:** [ToolErrorBlock.tsx](https://github.com/a-ghorbani/pocketpal-ai/blob/f83a9095fc24439153e404aecff66a3828b1d0d2/src/components/ToolErrorBlock/ToolErrorBlock.tsx) er porteret til den eksisterende iPhone-opgavedetalje i SwiftUI. Et trin uden sikker kvittering viser årsagen og angiver, om udfaldet er ubekræftet. Ingen ændring af selve udførelsen eller automatisk genforsøg. 144 lokale tests bestod; udseende på iPhone afventer. [MIT-licens](PocketPalAI-LICENSE.txt).

3. **PhoneClaw:** [Router.swift: classifyContextOperation](https://github.com/kellyvv/PhoneClaw/blob/31bf61d3219f597f62b7672f94475148bca5de19/Agent/Engine/Router.swift) er tilpasset til entydige forklaringsbeskeder om seneste svar, bundet til opgave-ID og ejer. Denne gren gennemfører ingen nye værktøjskald og ændrer ikke den eksisterende fil. 145 tests bestod, inklusive afvist søgekald og korrekt afslutning som forklaring. [Apache-2.0-licens](PhoneClaw-LICENSE.txt).

4. **Pi:** [agent.ts](https://github.com/earendil-works/pi/blob/e7138f14768d8a723159c82db3930944581775f2/packages/agent/src/agent.ts) og [agent-loop.ts](https://github.com/earendil-works/pi/blob/e7138f14768d8a723159c82db3930944581775f2/packages/agent/src/agent-loop.ts) er tilpasset som én ventende rettelse mellem sikre trin. Den påbegyndte handling kan afslutte; et endnu ikke påbegyndt værktøj må ikke køre på gamle krav. Samme opgave og gemte kvitteringer bevares. Rettelsen er først holdbar efter anvendelse. 146 lokale tests bestod, herunder rettelser under inferens og et værktøjstrin. [MIT-licens](PiAgent-LICENSE.txt).

5. **mobileLLM:** [DeterministicUTF8TokenEstimator i ContextCompiler.swift](https://github.com/nanguoyu/mobileLLM/blob/de7b465aada75cd5c0b4975b02bf56b36d067861/Packages/AgentRuntime/Sources/AgentRuntime/Context/ContextCompiler.swift) er tilpasset til valg af uddrag i FadedAIs prompt. Flersprogede uddrag tæller efter UTF-8 i stedet for samme pris pr. tegn; brugerkrav og seneste kilde prioriteres. Et estimat, ikke telefonens faktiske tokenisering. 147 lokale tests bestod. [MIT-licens](mobileLLM-LICENSE.txt).

**Næste: OpenMinis.** Den aktuelle upstream beskriver GPLv3 og en separat iSH/Alpine-runtime. FadedAI har i forvejen sit eget v86/Buildroot-arbejdsrum. Ingen OpenMinis-kode eller ny runtime er tilføjet, og de fem projekter efter OpenMinis er ikke påbegyndt. Ingen Landsby-ændring, push, workflow eller IPA-build.
