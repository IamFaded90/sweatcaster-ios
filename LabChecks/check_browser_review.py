from pathlib import Path
src = (Path(__file__).resolve().parents[1] / 'EngineLab/LabComputerScreen.swift').read_text(encoding='utf-8')
review = src.split('private struct BrowserChecklist {')[1]
assert 'fields.map { $0.rawValue }' in review
assert 'case name = "Navn"' in review
assert 'Field(rawValue: $0)' in review
assert 'UserDefaults.standard.removeObject(forKey: storageKey)' in review
assert 'owner.uuidString + "." + pc.id' in src
assert 'review.position += 1' in review
assert all(x not in review for x in ('input(', 'TextField(', 'SecureField(', 'LabComputerPairing', 'URLSession', 'UIImage'))
assert 'observation.consume(token, digest: digest' in src
assert 'if key == "click"' in src and 'Manuelt bekræftet' in src
print('PASS browser checklist source invariants')
if __name__ == '__main__':
    import sys, subprocess
    if '--swift' in sys.argv:
        code = 'import Foundation\nstruct BrowserChecklist {' + review.split('private struct BrowserChecklistEditor')[0] + """
let key = "test." + UUID().uuidString
let other = "test." + UUID().uuidString
var a = BrowserChecklist()
a.fields = [.email,.address,.terms]
a.save(key)
var b = BrowserChecklist()
b.restore(other)
precondition(b.fields.isEmpty)
b.restore(key)
precondition(b.fields == a.fields && b.position == 0)
b.position = 3
precondition(b.title.contains("intet sendt"))
UserDefaults.standard.set(["Besked", "unknown", "Vilkår"], forKey:key)
b.restore(key)
precondition(b.fields == [.message,.terms])
UserDefaults.standard.removeObject(forKey:key)
b.restore(key)
precondition(b.fields.isEmpty)
print("PASS Swift review order, scope, unknown field, completion and deletion")
"""
        subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift','-'],input=code.encode(),check=True)
