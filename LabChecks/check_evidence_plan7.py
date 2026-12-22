from pathlib import Path
import subprocess
source=Path('EngineLab/LabDeliveryView.swift').read_text(encoding="utf8")
code='import Foundation\n'+source[source.index('enum FadedEvidence {'):]+r'''
func hit(_ host:String,_ text:String,_ read:Bool=true) -> FadedEvidence.Input {
    .init(url:URL(string:"https://"+host+"/")!,text:text,read:read)
}
let text="Den nye maskine kommer med en let og hurtig processor der gør det muligt at arbejde hjemmefra med mange opgaver på samme tid."
let one=hit("a.example",text)
let copies=FadedEvidence.assess([one,one,hit("b.example","Nyhed: "+text),hit("c.example","Kun titel",false)])
precondition(copies.unique==1 && copies.similar==1 && copies.copies==1)
let numbers=FadedEvidence.assess([hit("a.example",text+" 16 GB"),hit("b.example",text+" 32 GB")])
precondition(numbers.unique==2)
let price=FadedEvidence.assess([hit("skip.example","Mac Mini koster 99 kr.",false),hit("a.example","Mac Mini koster 5.499 kr."),hit("b.example","Mac Mini koster 5999 DKK.")],query:"Hvad koster Mac mini?")
precondition(price.differentPrices && price.pricePairs.first!.0==1 && price.pricePairs.first!.1==2 && !price.recent)
let late=FadedEvidence.assess(Array(repeating:hit("skip.example","Title",false),count:20)+[hit("a.example","Mac Mini koster 5.499 kr."),hit("b.example","Mac Mini koster 5999 DKK.")])
precondition(late.pricePairs.first!.0==20 && late.pricePairs.first!.1==21)
let same=FadedEvidence.assess([hit("a.example","Mac Mini koster 5.499 kr."),hit("b.example","Mac Mini koster 5499 DKK.")])
precondition(!same.differentPrices)
let opposite=FadedEvidence.assess([hit("a.example","Denne model er vandtæt."),hit("b.example","Denne model er ikke vandtæt.")])
precondition(opposite.conflicts.count==1)
precondition(FadedEvidence.assess([hit("a.example",text,false)]).unique==0)
print("PASS copies, similar articles, numeric variants, Danish prices, source indices, opposing claims, snippets")
'''
subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift','-'],input=code.encode(),check=True)
