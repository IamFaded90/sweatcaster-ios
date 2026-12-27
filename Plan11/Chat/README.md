# Plan 11 · Chat og AI-assistenten

Runde: Chat og AI-assistenten — analyse (fase 1 + 1B) og implementering i app-laget (fase 2).
Gren: `muse/chat` i `IamFaded90/sweatcaster-ios`, fra baseline 07fbee5 (`codex/fadedai-dark-chat-review`).

## Commits

- Kode (fase 2, 18 Swift-filer i `App/`): [`d70d35b51605ad824f5be9c156ebb763bc7e335b`](https://github.com/IamFaded90/sweatcaster-ios/commit/d70d35b51605ad824f5be9c156ebb763bc7e335b)
- Dokumentation (denne mappe): committet oven på kode-committen på samme gren; se grenens head.

## Indhold

| Fil | Indhold |
|---|---|
| 01-kortlaegning.md | Kortlægning og analyser 01a–01d samlet (chatflader, motor/værktøjer, hukommelse/medier/status, værktøjs-dybdeanalyse) |
| 02-research-og-qol.md | Research mod modne chat-/agentprodukter + 42 QoL-punkter |
| 03-fejl-og-mangler.md | Fejl og mangler med status (rettet / Codex-opgave / åben) |
| 04-visuelle-sammenligninger.md | Godkendte skitser vs. hvad der blev bygget |
| 05-implementerede-forbedringer.md | Fase 2's leverancer pr. punkt med statusmarkering |
| 06-vaerktoej-inventar.md | Alle 50 værktøjsnavne med system, approval, R/W og nåbarhed |
| 07-testlog.md | Testlog (0 enhedstests — ingen build) + iPhone-scenarier + M0-testpakken (60 danske beskeder) |
| 08-integration-codex.md | Codex-opgaver C-1…C-18 + tillidsopgaver T-1/T-2 |
| 09-kvalitetsvurdering.md | Scores før/efter pr. underside + ærlig afstand til 95 |
| 10-qol.md | QoL-listen (42 punkter) |
| 11-selvkitik.md | Selvritik SK-1…SK-15 + tillæg med de rettelser, der blev anvendt før push |

## Ærlighedsnote

Alt i denne runde er **implementeret + statisk kontrolleret**. Intet er kompileret, enhedstestet eller kørt på enhed — runden har efter Plan 11-reglerne ingen build, ingen merge og ingen PR. Codex integrerer fra `muse/chat` og tager motoropgaverne i 08.
