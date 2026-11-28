const fs=require("fs"), vm=require("vm"), assert=require("assert/strict"), path=require("path");
const dir=path.resolve(__dirname,"../../App/Assets/Village/story");
function engine(){
 const ctx=vm.createContext({});
 for(const file of ["ink.js","bridge.js"]) vm.runInContext(fs.readFileSync(path.join(dir,file),"utf8"),ctx,{timeout:3000});
 return ctx.FadedVillageStory;
}
function start(id) {
 const bridge=engine(), json=fs.readFileSync(path.join(dir,id+".json"),"utf8");
 return {bridge,json,beat:JSON.parse(bridge.start(json,["Adam","Eva","Noah"]))};
}
function choose(game,prefix) {
 const choice=game.beat.choices.find(c=>c.text.startsWith(prefix));
 assert(choice,"Missing choice "+prefix+" in "+game.beat.text);
 const resumed=engine(); resumed.resume(game.json,game.beat.state);
 const next=JSON.parse(game.bridge.choose(choice.index));
 assert.deepEqual(JSON.parse(resumed.choose(choice.index)),next,"Resume must not replay or skip a beat");
 game.beat=next; return next;
}
const crime=start("premiere");
assert(!crime.beat.choices.some(c=>c.text.includes("fremlæg")));
for(const action of ["Gå ind","Undersøg det","Undersøg videre","Tal med Adam","Lad mig","Gå til teknik","Læs loggen","Tag oplysningen","Tilbage til","Tal med Adam","Låsen registrerede","Notér","Gå til caféen","Spørg Eva","Tak","Spørg Noah","Undersøg caféen","Se caféens","Tag tilbage","Saml beboerne","Eva","Gennemgå","Saml beboerne","Adam"]) choose(crime,action);
assert(crime.beat.tags.includes("outcome:solved"));
assert(crime.beat.text.includes("ændrede Adam sit alibi"));
assert.equal(crime.beat.choices.length,0);
assert.throws(()=>crime.bridge.choose(0));
for(const trusting of [true,false]) {
 const game=start("missing-film");
 choose(game,"Spørg");
 choose(game,trusting?"Jeg tror":"Hvorfor");
 choose(game,trusting?"Gå til teknik":"Undersøg teknik");
 for(const action of ["Åbn æsken","Find ud","Læs udlevering","Undersøg videre","Tag filmen"]) choose(game,action);
 assert(game.beat.tags.includes("outcome:solved"));
 assert.equal(game.beat.choices.length,0);
 assert.equal(game.beat.text.includes("forhastede mistanke"),!trusting);
}
const isolated=start("premiere");
assert.throws(()=>isolated.bridge.choose(99));
assert.throws(()=>isolated.bridge.choose("0"));
assert(isolated.beat.text.includes("Adam"));
console.log("PASS: both bundled Ink stories, distinct consequences, evidence-gated accusation, wrong accusation recovery, every transition resumed, invalid/stale choices.");
