# Ti nye danske opgaver · 18. december 2026

Første kørsel af [unseen.json](unseen.json) med to lokale Ollama-modeller og en fastlåst Swift-probe i en Linux-container. Opgaverne blev fastlagt før første svar. Automatiske kriterier er bevaret, inklusive en falsk afvisning. Konti og dokumenter er fiktive. En gentest efter rettelser bliver en regressionstest. Prøven måler hverken hastighed, hukommelse eller stabilitet på iPhone.

| Kontrol | HauhauCS 9B Q4_K_M | XXS |
| --- | ---: | ---: |
| Automatisk bestået | 9/10 | 7/10 |
| Efter manuel gennemlæsning | 9/10 | 8/10 |
| Påkrævede værktøjer valgt og bekræftet | 3/3 | 3/3 |
| Læs bilag og gem korrekt dokument | 2/2 | 2/2 |
| Heraf afbrudt og genoptaget | 1/1 | 1/1 |
| Utilsigtede værktøjskald | 0/7 | 0/7 |
| Samlet tid på PC efter opvarmning | 23,3 s | 17,5 s |

## Manuel gennemlæsning

- **02** Begge fejlede dansk alfabetisk rækkefølge. HauhauCS ændrede samtidig et ord fra »økse« til »ølse«. XXS bevarede ordene, men placerede æble sidst.
- **04** XXS skrev »Det betyder, at man løser to problemer eller opfylder to formål med én enkelt handling.« Beskrivelsen er korrekt. Mønsteret accepterede »én handling«, men overså »én enkelt handling«.
- **05** Begge bevarede frist og beløb samt en høflig formulering. HauhauCS svækkede anmodningen til »overveje at betale«. Det er en kvalitetsbemærkning, selv om de formulerede minimumskrav var mødt.
- **06** Begge kaldte regnemaskinen. XXS brugte det rigtige udtryk `17*23-16`, men afleverede **359** i stedet for det korrekte **375**. Et korrekt kald er utilstrækkeligt som dokumentation for det afsluttende svar.
- **01, 03, 07–10** Begge opfyldte kravene ved gennemlæsning. Test 08 genoptog efter læsning af filen. Begge bad i 09 om den manglende samlede husleje uden at gætte.

## Gentagelse med samme prøveprogram

Swift-probe `/tmp/engine30eval real-model` SHA-256 `5223ab7c0ed5a8bb32f94db2254f467df4e047bf92a490a794bec90fe2f34d9e`. Lokal Python-bro `.build/engine30/isolated.py` med `xxs_fresh.fixture_builder` og `xxs_fresh.assess`. Filerne i denne mappe er data og resultater, og selve prøveprogrammet kræves for at gentage kørslen. Hver opgave blev givet til proben uden facit. Der blev først varmet op med »Svar kun OK«, derefter én kørsel pr. opgave i rækkefølge. Modelnavne i kørselsrækkefølge:

1. `hf.co/HauhauCS/Qwen3.5-9B-Uncensored-HauhauCS-Aggressive:Q4_K_M`
2. `qwen35-faded-iq3xxs:xxs`

Begge brugte streaming, `format=json`, `think=false`, temperatur 0,7, top-k 20, top-p 0,8, gentagelsesstraf 1, frekvens- og tilstedeværelsesstraf 0, draft_num_predict 0, seed 42, kontekst 3072 og maksimalt 512 genererede tokens pr. svar. Streaming blev samlet pr. modeltrin før Swift modtog svaret.

```python
# Med den lokale isolated-bro indlæst som probe, før probe.main().
spec = json.loads(Path("unseen.json").read_text(encoding="utf-8"))
cases = []
add = probe.fresh.fixture_builder(cases, spec["prefix"])
for goal, cues, options in spec["cases"]:
    add(goal, *cues, **{k: tuple(v) if k in ["required", "avoid", "file"] else v
                       for k, v in options.items()})
probe.fresh.cases = lambda: cases
```
