from pathlib import Path
import subprocess
source=Path('Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentMailEvidence.swift').read_text(encoding='utf8')
code='import Foundation\nenum Mail {\n'+source[source.index('public static func inboxReviewQuery'):source.index('static func inboxReviewQuery(for task')]+''' }
for q in ["Kan du kigge om jeg har fået vigtig e-mails","Vil du lige se, om jeg har modtaget en vigtig mail?","Har jeg fået vigtige mails?","Er der noget vigtigt i min indbakke?","Tjek min Gmail for nye vigtige e‑mails"] { precondition(Mail.inboxReviewQuery(q)=="in:inbox",q) }
precondition(Mail.inboxReviewQuery("Vis mine vigtige ulæste mails")=="in:inbox is:unread")
for q in ["Vis vigtige mails fra Anne","Har jeg fået vigtig mail i dag?","Tjek vigtige mails om skat","Vis vigtige mails og send dem","Vis ikke vigtige mails","Kan du se min Gmail?","Oversæt: Har jeg fået vigtig mail?"] { precondition(Mail.inboxReviewQuery(q)==nil,q) }
print("PASS Swift Gmail 6/6 inbox, 7/7 exclusions")
var calendar = Calendar(identifier:.gregorian)
calendar.timeZone = TimeZone(identifier:"Europe/Copenhagen")!
let date = calendar.date(from:DateComponents(year:2026,month:3,day:29,hour:12))!
func filtered(_ t:String) -> String? { Mail.filteredInboxQuery(t,now:date,calendar:calendar) }
precondition(filtered("Vis mine ulæste mails fra Liv med emnet Budget") == #"in:inbox is:unread from:"liv" subject:"budget""#)
precondition(filtered("Find mails fra jo+test@example.org") == #"in:inbox from:"jo+test@example.org""#)
precondition(filtered("Vis vigtige mails om skat") == #"in:inbox "skat""#)
precondition(filtered("Vis mails som Gmail har markeret som vigtige") == "in:inbox is:important")
precondition(filtered("Har jeg fået vigtige mails?") == nil)
let start = calendar.startOfDay(for:date)
let bounds = "after:" + String(Int(start.timeIntervalSince1970)-1) + " before:" + String(Int(start.timeIntervalSince1970)+23*3600)
for day in ["i dag","2026-03-29","fra 2026-03-29"] {
    precondition(filtered("Vis mails "+day) == "in:inbox "+bounds,day)
}
precondition(filtered("Vis mails fra i går") == filtered("Vis mails 2026-03-28"))
for q in ["Vis mails fra Liv eller Peter","Vis mails 2026-02-31","Vis mails om ferie og svar","Vis mails fra Liv -is:unread","Oversæt: Vis mails fra Liv","Vis ikke mails fra Liv"] {
    precondition(filtered(q)==nil,q)
}
print("PASS Swift sender, subject, topic, importance, DST day, invalid constraints")
'''
subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift','-'],input=code.encode(),check=True)
