"""Fast source contracts for local changes. No builds, network or model calls."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def source(name):
    return (ROOT / name).read_text(encoding="utf-8")


class ChatStudioChecks(unittest.TestCase):
    def test_finish_is_independent_of_model_annotations(self):
        loop = source("Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/PhoneAgentLoop.swift")
        for token in ("planGoal", "completionCheck", "hasGoal", "AgentFinishPolicy.reviewInput"):
            self.assertNotIn(token, loop)
        self.assertIn("for prompt in reviewPrompts", loop)
        self.assertIn("delivery.plan.incomplete", loop)
        self.assertIn("delivery.evidence.missing", loop)
        self.assertLess(loop.index("AgentFinishPolicy.issue("), loop.index("task.message = task.resultsChecked ?"))

    def test_today_opens_owner_scoped_review(self):
        view = source("App/AgentTodayOverview.swift").split("struct TodayDecisions:", 1)[1].split("struct AgentTodayOverview:", 1)[0]
        self.assertIn("$0.owner == owner", view)
        self.assertIn("PhoneAgentTaskDetail(id: task.id, owner: owner)", view)
        self.assertNotIn("agent.approve", view)

    def test_local_settings_exclude_private_drafts(self):
        studio = source("App/OfflineStudio.swift").split("struct PhoneImageOptions {", 1)[1].split("}", 1)[0]
        for field in ("Data", "UIImage", "prompt", "URL"):
            self.assertNotIn(field, studio)
        select = source("App/OfflineStudioImages.swift").split("func selectPhoneImageModel", 1)[1].split("func localImageMenus", 1)[0]
        self.assertLess(select.index("if privateSession"), select.index("phoneImageOptions[imageModel]"))
        self.assertIn("importedLoRAs.contains(name)", select)

    def test_pc_video_uses_advertised_single_image_modes(self):
        video = source("App/PCVideoGenerationView.swift")
        self.assertIn('$0.photos == 1', video)
        for mode in ("wan-image", "wan22-image", "animatediff"):
            self.assertIn('"' + mode + '"', video)
        self.assertIn("modeDrafts[old]", video)
        self.assertIn("modeDrafts[new]", video)


if __name__ == "__main__":
    unittest.main()
