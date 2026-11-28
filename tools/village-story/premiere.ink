VAR agent0 = "Adam"
VAR agent1 = "Eva"
VAR agent2 = "Noah"
VAR clock = false
VAR key = false
VAR camera = false
VAR heard0 = false
VAR heard1 = false
VAR heard2 = false
VAR pressed = false

-> arrival
=== arrival ===
# room:video
# speaker:narrator
# mood:serious
Biografens ejer er fundet død efter premieren. {agent0}, {agent1} og {agent2} var de sidste gæster. Ingen andre er gået ind siden. Du styrer efterforskningen i en fiktiv historie.
+ [Gå ind og undersøg biografen] -> cinema

=== cinema ===
# room:video
# speaker:narrator
# mood:serious
Projektoren er stoppet. Et ur ligger på gulvet ved døren, som kun kan åbnes med et personligt kort.
+ {not clock} [Undersøg det standsede ur] -> find_clock
+ [Tal med {agent0}] -> alibi0
+ [Gå til teknikrummet] -> workshop
+ [Gå til caféen] -> cafe
+ {clock && key && camera && heard0 && heard1 && heard2} [Saml beboerne og fremlæg sagen] -> accusation

=== find_clock ===
~ clock = true
# room:video
# speaker:narrator
# clue:clock
Uret standsede klokken 22.14. Vagten hørte et slag på præcis det tidspunkt. Døren var låst; den, der kom ind, måtte have brugt et nøglekort.
+ [Undersøg videre] -> cinema

=== alibi0 ===
~ heard0 = true
# room:video
# speaker:0
# mood:nervous
Jeg gik hjem 22.05. Jeg havde mit kort, nummer ét, i lommen hele aftenen. Nej, jeg så ikke nogen gå ind.
+ {key && not pressed} [Låsen registrerede dit kort klokken 22.14] -> press0
+ [Lad mig undersøge det] -> cinema

=== press0 ===
~ pressed = true
# room:video
# speaker:0
# mood:surprised
Så var jeg der måske senere. Jeg kom tilbage efter min jakke. Jeg burde have sagt det fra starten.
+ [Notér det ændrede alibi] -> cinema

=== workshop ===
# room:research
# speaker:narrator
Teknikrummets skærm viser dørens log. Der er også en liste over aftenens tre kort.
+ {not key} [Læs loggen og kortlisten] -> find_key
+ [Tilbage til biografen] -> cinema
+ [Gå til caféen] -> cafe

=== find_key ===
~ key = true
# room:research
# speaker:narrator
# clue:key
Kort nummer ét tilhører {agent0}. Det åbnede biografen klokken 22.14. Teknikeren har kontrolleret loggen: ingen kort var kopieret eller lånt ud.
+ [Tag oplysningen med] -> workshop

=== cafe ===
# room:cafe
# speaker:narrator
To kopper står stadig på cafébordet. Kameraet ved disken har udsigt over begge stole.
+ [Spørg {agent1}] -> alibi1
+ [Spørg {agent2}] -> alibi2
+ {not camera} [Se caféens optagelse] -> find_camera
+ [Tilbage til biografen] -> cinema

=== alibi1 ===
~ heard1 = true
# room:cafe
# speaker:1
# mood:calm
Jeg sad her med {agent2} fra 22.10 til 22.20. Mit kort er nummer to. Kameraet burde kunne bekræfte, at vi blev her.
+ [Tak, jeg tjekker det] -> cafe

=== alibi2 ===
~ heard2 = true
# room:cafe
# speaker:2
# mood:serious
Jeg så ikke selve hændelsen. Men jeg var her sammen med {agent1}, da uret i biografen standsede. Mit kort er nummer tre.
+ [Undersøg caféen videre] -> cafe

=== find_camera ===
~ camera = true
# room:cafe
# speaker:narrator
# clue:camera
Optagelsen viser {agent1} og {agent2} uafbrudt ved bordet fra 22.10 til 22.20. {agent0} er ikke med på optagelsen.
+ [Tag tilbage med sporet] -> cinema

=== accusation ===
# room:video
# speaker:narrator
Du har kortloggen, tidspunktet og den sammenhængende optagelse. Hvem peger beviserne på?
+ [{agent0}] -> correct
+ [{agent1}] -> wrong
+ [{agent2}] -> wrong
+ [Jeg vil undersøge mere først] -> cinema

=== correct ===
# room:video
# speaker:narrator
# outcome:solved
Du opklarer sagen. {agent0}s kort åbnede døren på gerningstidspunktet, mens de to andre er på caféens optagelse. {pressed:Da du fremlagde loggen, ændrede {agent0} sit alibi.|Kortloggen modsagde {agent0}s alibi om at være gået hjem.}
-> END

=== wrong ===
# room:video
# speaker:narrator
# outcome:retry
Den anklage holder ikke. Caféens optagelse giver vedkommende et alibi. Sammenhold kortets nummer med tidspunktet, før du prøver igen.
+ [Gennemgå beviserne igen] -> cinema
