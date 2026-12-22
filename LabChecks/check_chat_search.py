"""Run the actual search suggestion logic offline with the Swift interpreter."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1] / "EngineLab"
web = (root / "LabWeb.swift").read_text(encoding="utf-8")
core = (root.parent / "Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentIntent.swift").read_text(encoding="utf-8")
price = core[core.index("public enum AgentPublicPrice"):core.index("enum AgentTaskList {")]
probe = "import Foundation\n" + price + web[web.index("enum LabSearchIntent {"):] + """
func check(_ question: String, _ expected: String?, prior: String? = "Aalborg Zoo", fresh: Bool = false) {
    precondition(LabSearchIntent.query(question, previous: prior, currentTopic: fresh) == expected, question)
}
check("Du har vel adgang til internettet hvor du kan slå det op", "Aalborg Zoo")
check("Kan du slå det op?", "", prior: nil)
check("Look it up", "Aalborg Zoo")
check("Søg på nettet efter museer", "Søg på nettet efter museer")
check("Vejret i Hobro i dag", "Vejret i Hobro i dag", fresh: true)
check("Søg ikke på nettet", nil)
check("Svar uden at søge på nettet", nil)
check("Hej", nil)
check("Hvad betyder internet?", nil)
check("Hvad koster en Mac mini", "Hvad koster en Mac mini")
check("Kan du finde en med 16 gb ram", "Hvad koster en Mac mini med 16 gb ram", prior: "Hvad koster en Mac mini")
check("Med havudsigt", "Pris på hotel Med havudsigt", prior: "Søg på nettet efter Pris på hotel?")
check("Hvad koster min forsikring?", nil)
check("Find en med hjul", nil, prior: nil)
check("Find den billigste Mac mini med 16 GB RAM", "Find den billigste Mac mini med 16 GB RAM")
check("Sammenlign priser på høretelefoner", "Sammenlign priser på høretelefoner")
check("Find den billigste billet til min rejse", nil)
check("Søg ikke efter priser på højttalere", nil)
print("PASS 18 search routing cases")
"""
subprocess.run(["docker", "run", "--rm", "--network", "none", "--pull", "never", "-i", "swift:6.2.1", "swift", "-"],
               input=probe.encode(), check=True)
