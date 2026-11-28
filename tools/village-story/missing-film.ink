VAR agent0 = "Adam"
VAR agent1 = "Eva"
VAR agent2 = "Noah"
VAR case_open = false
VAR receipt = false
VAR listened = false
VAR blame = false
-> start

=== start ===
# room:video
# speaker:narrator
Filmaftenen begynder om ti minutter, men premierefilmen er væk. {agent1} bliver beskyldt for at have taget den. Kan du finde den, før aftenen går i vasken?
+ [Spørg, hvad der skete] -> witness

=== witness ===
# room:video
# speaker:1
# mood:nervous
Jeg ryddede kun op. Der stod en æske uden navn ved projektoren. {agent0} bad mig stille den i teknikrummet.
+ [Jeg tror dig. Vi leder sammen] -> trust
+ [Hvorfor sagde du ikke det straks?] -> doubt

=== trust ===
~ listened = true
# room:video
# speaker:1
# mood:happy
Tak. Jeg lagde mærke til en lille sølvfarvet etiket på æsken. Den kan hjælpe os med at finde den.
+ [Gå til teknikrummet] -> workshop
+ [Spørg på caféen først] -> cafe

=== doubt ===
~ blame = true
# room:video
# speaker:1
# mood:serious
Fordi alle talte i munden på mig. Du må gerne spørge {agent0}. Jeg vil bare hjælpe.
+ [Lad os tage det roligt og lede sammen] -> trust
+ [Undersøg teknikrummet selv] -> workshop

=== workshop ===
# room:research
# speaker:narrator
Der står tre filmæsker på hylden. En af dem har en sølvfarvet etiket; på bordet ligger en udleveringsseddel.
+ {not case_open} [Åbn æsken med sølvetiketten] -> box
+ {not receipt} [Læs udleveringssedlen] -> paper
+ [Spørg {agent0}] -> technician
+ [Gå til caféen] -> cafe
+ {case_open && receipt} [Tag filmen med til biografen] -> finish

=== box ===
~ case_open = true
# room:research
# speaker:narrator
# clue:film
Filmen ligger i æsken. På indersiden står aftenens titel. Der er intet, der tyder på tyveri.
+ [Find ud af, hvorfor den står her] -> workshop

=== paper ===
~ receipt = true
# room:research
# speaker:narrator
# clue:receipt
Sedlen siger: Premierefilm til lydkontrol. Afleveres i biografen før 20.00. Teknikrummets kopi mangler markeringen for tilbagelevering.
+ [Undersøg videre] -> workshop

=== technician ===
# room:research
# speaker:0
# mood:surprised
Åh, den stillede jeg selv til lydkontrol. Jeg troede, jeg havde hentet den igen. Det var min fejl, ikke {agent1}s.
+ [Lad os få filmaftenen i gang] -> workshop

=== cafe ===
# room:cafe
# speaker:2
# mood:calm
Jeg så {agent1} bære æsken til teknikrummet, helt åbent. Det lignede en opgave. Det er nok værd at lytte, før vi beskylder nogen.
+ [Gå til teknikrummet] -> workshop
+ {not listened} [Gå tilbage og lyt til {agent1}] -> trust

=== finish ===
# room:video
# speaker:narrator
# outcome:solved
Filmaftenen er reddet. {listened:Du lyttede til {agent1} og fulgte etiketten.|Du fandt filmen på hylden og bekræftede dens vej med sedlen.} {blame:Du får også rettet den forhastede mistanke.} Beboerne sætter sig, og projektoren starter.
-> END
