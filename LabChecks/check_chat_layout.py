from pathlib import Path
src = Path(__file__).resolve().parents[1] / 'EngineLab'
view, private, gmail = [(src / name).read_text(encoding="utf-8") for name in
    ("LabView.swift","LabPrivateChat.swift","LabChatArtwork.swift")]
assert view.index("ScrollViewReader { reader") < view.index(".safeAreaInset(edge: .bottom") < view.index('accessibilityIdentifier("chat.composer")')
assert "old.nearBottom, old.height != current.height" in view
assert "if !homeVisible && chat.mailRequest == nil" in view
assert ".lineLimit(1...6).focused($composing)" in view
assert ".scrollDismissesKeyboard(.interactively)" in view
assert "placement: .keyboard" not in view
bar = view.split("private var textComposer:",1)[1]
assert bar.index("TextField(") < bar.index("HStack(spacing: 4)") < bar.index('Button("Luk tastatur"') < bar.index("Spacer(minLength: 0)") < bar.index('Label("Send"')
print("PASS separate input and action rows, inline keyboard dismissal")
assert private.index("if unlocked && phase == .active") < private.index("ScrollViewReader") < private.index("privateComposer") < private.index("Lås privat chat op")
assert private.index('private var privateComposer') < private.index('TextField("Privat besked"')
assert ".lineLimit(1...4)" in private and "reader.scrollTo(count - 1" in private
assert 'primary("Læs én gang")' in gmail and 'primary("Forbind Gmail"' in gmail
assert 'gmail.login.notice' in gmail
print("Chat source checks passed (no iOS runtime validation)")
chat = (src / "LabChat.swift").read_text(encoding="utf-8")
assert "let turns = Self.chatTurns(previous, excluding: item.id)" in chat
assert "let scoped = scopedContext(session)" in chat and "session.belongs($0)" in chat
filtering = chat.split("private static func chatTurns",1)[1].split("func contextPreview",1)[0]
for guard in ("$0.state == .completed", "$0.hasSharedFile != true", "$0.receipts.isEmpty", "$0.isSharedExcerpt != true", "$0.revision == nil", "!$0.requiresEvidence", ".suffix(6)"):
    assert guard in filtering, guard
assert "Self.chatTurns(LabHistoryScope.matching(Array(scoped[...index])" in chat
assert "model:anchor.model, provider:anchor.cloudProvider" in chat
assert "LabHistoryScope.matching(contextRows, model:modelID, provider:approved?.label)" in chat
assert "review.text == chat.contextPreview(branch: branch)" in view
assert "chat.attachment = review.text" in view
assert "LabFrameMeter(streaming:" in view
print("A20 / A34 source contracts passed")

assert 'scrollingManually = phase == .interacting' in view
assert 'if followReply && !scrollingManually' in view
assert 'Gå til nyeste besked' in view
assert 'missingInbox ? "Prøv igen"' in view
assert 'Gmail · opslag ikke bekræftet' in view
assert 'LabFrameMeter(streaming: chat.busy && !chat.preview.isEmpty)' in view
print("R10 source guards: streaming, manual scroll and Gmail states")
priority = view.split("private var priorityRows:",1)[1].split("private var botStrip:",1)[0]
assert "LabWorkScope.snapshot(owner: chat.bot.id" in priority
assert "$0.archived != true" in priority and "LabWorkScope.waiting.ordered" in priority
assert ".prefix(3)" in priority and "chat.openTask(item)" in priority
assert "chat.send(" not in priority and "chat.refuse(" not in priority
card = view.split("private func approvalCard(",1)[1].split("@ViewBuilder private func row",1)[0]
assert "chat.approval.accept" in card and "chat.approval.reject" in card
assert "chat.refuse(item)" in card and "chat.send(resuming: item, approve: true)" in card
assert ".accessibilityElement(children: .contain)" in card and ".privacySensitive()" in card
assert "guard followReply, !scrollingManually, old.nearBottom" in view
print("R14 home, approval controls and manual-scroll source contracts passed")

# Build 9 exhausted the main stack walking the entire modifier chain at launch.
assert "let content: @MainActor () -> AnyView" in view
for parent, child in (("body","sheets"), ("sheets","workflowSheets"),
                      ("workflowSheets","profileSheets"), ("profileSheets","accountSheets"),
                      ("accountSheets","activeChat"), ("activeChat","speakingChat"),
                      ("speakingChat","conversation")):
    assert "var "+parent+": some View {\n        LabViewLayer { AnyView(self."+child+") }" in view
print("PASS seven deferred view boundaries in launch path")

panel = gmail.split("struct ChatDestinationPicker: View",1)[1]
route = view.split("LabChatRoute(remote:",1)[1].split(".disabled",1)[0]
assert all("routeChoice = ." + name in route for name in ("phone","pc","cloud"))
assert all(word not in route for word in ("settings =", "chat.useLocal()", "computer ="))
assert "finish(nil)" in panel.split('Button("Luk")',1)[1].split("}",1)[0]
assert "chat.saveModel()" in panel and "chat.engineLabel == nil" in panel
assert "chat.bot.access.services && chat.bot.access.cloud" in panel
assert "LabCloud.configure" in panel and "config.freeOnly" in panel
assert all(x not in panel for x in ("chat.send(", "chat.draft =", "chat.draft +=", "chat.submit("))
assert "routeChoice = chat.usesPC ? .pc" in view
print("Chat destination source checks passed")
