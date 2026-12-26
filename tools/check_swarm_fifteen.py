"""Source-level integration checks only. Run device checks in SWARM-FEMTEN-TRIN.md too."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
app = root / "App"
cast = root / "Dependencies" / "CastBrowser" / "Sources" / "CastBrowserFeature"


def read(directory, name):
    return (directory / (name + ".swift")).read_text(encoding="utf-8-sig")


def check(ok, reason):
    if not ok:
        raise SystemExit("FAIL " + reason)
    print("ok", reason)


def main():
    home = read(app, "HomeView")
    work = read(app, "ContinueView")
    dash = read(app, "HomeDashboard")
    nav = read(app, "HomeNavigation")
    picker = read(app, "FadedNavigationWheel")
    plan = read(app, "DayPlanView")
    film = read(cast, "AppScreens")
    music = read(app, "MusicView")
    chat = read(app, "ChatView")
    check('model.isDemo' in home.split('selectedHomeTab == Space.resume.rawValue', 1)[1]
          .split('FadedContinueView(', 1)[0] and 'if !demo { PinnedPhoneResult' in dash,
          "demo isolates the real work destination and pin")
    presentation = read(app, "HomePresentation")
    check('homeChatFocus = true' in dash and '$homeChatFocus' in presentation
          and 'focusRequest = false' in chat, "one-shot focus from home")
    if "selectedHomeTab" in presentation:
        check(not re.search(r"\b(?:fileprivate|private)\s+var\s+selectedHomeTab\b", home),
              "embedded chat can read Home's selected tab across files")
    check('NavigationWheelLoop.fixedRoutes' in picker and 'Faste faner' in picker
          and re.search(r'row\("Alle faner",[^\n]*\.allTabs\)', nav)
          and re.search(r'tile\("Film",[^\n]*open\(\.entertainment\)', nav)
          and re.search(r'tile\("Musik",[^\n]*open\(\.music\)', nav),
          "media and wheel remain reachable")
    check('DayPlan.request(message)' in read(app, "ChatTransport")
          and 'DayPlan.request(message)' in read(app, "AgentChatSending")
          and "DayPlanView(bot: bot, initialDraftID: item.key)" in work,
          "both chats open the existing planner and Work reopens its ID")
    check('requiresAvailableTime: true' in plan and 'draft.tasks.contains(request.task)' in plan
          and 'plan?.slots.contains(request.slot)' in plan and 'calendar_create' in plan,
          "booking requires a current proposal and review")
    switch = plan.split('private func changeDay', 1)[1].split('private func add', 1)[0]
    check('browsing.select' in switch and 'library.save' not in switch, "browsing a date never writes")
    check('PhoneAgentTaskDetail(id: item.key, owner: item.owner)' in work
          and 'accessibleOwner(item.owner)' in work and 'PhoneResultPin.setting(nil' in read(app, "PhoneAgentCoordinator"),
          "work uses both IDs and deletion unpins")
    check("FadedOptics" not in read(app, "Components") + read(cast, "FilmDesign")
          and "FilmArtwork()" not in film and 'FadedArtwork(.music)' not in music,
          "removed decorative media artwork")
    check('videoConfirmed(by: id)' in film and 'if let url = video.verifiedPosterURL' in film
          and 'compactControls' in film and 'hasDuration' in film, "film artwork is conditional")
    check("MusicOverviewPlayer(" in music and "if section != .home { MusicMiniPlayer" in music
          and "else if !overviewControlsVisible { MusicMiniPlayer" in music
          and "struct MusicPlaybackBar" not in music
          and re.search(r'if !privateStudioPresented && space != \.notes\s*\{\s*HStack[^\n]*\n\s*if space != \.music \{ MusicMiniPlayer', nav),
          "single music controls and clear chat")
    check("Hent pakken først" not in chat + read(app, "AgentChatContent") + read(app, "OfflineStudioChat") + plan,
          "example adjustment is not fixed UI text")


if __name__ == "__main__":
    main()
