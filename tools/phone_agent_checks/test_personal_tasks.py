import unittest

from personal_tasks import recommends


class RecommendationChecks(unittest.TestCase):
    def test_choice_is_explicit(self):
        rows = "Aster 855 DKK\nBirk 900 DKK\n"
        for label in ("Laveste pris: Aster", "Laveste leverede pris: Aster", "Vælg Aster",
                      "Aster (855 DKK) er billigere end Birk (900 DKK).", "Det billigste valg er Aster til 855 DKK"):
            self.assertTrue(recommends(rows + label, "Aster", "Birk", 855))
        for label in ("", "Vælg ikke Aster", "Laveste pris: Birk",
                      "Birk (900 DKK) er billigere end Aster.", "Hvis Aster er billigere end Birk.",
                      "Aster (855 DKK) er ikke billigere end Birk.", "Laveste pris: Aster\nDet billigste valg er Birk",
                      "Laveste pris: Aster\nJeg anbefaler Birk"):
            self.assertFalse(recommends(rows + label, "Aster", "Birk", 855))
        self.assertFalse(recommends("Aster 855 DKK\nBirk\nVælg Aster", "Aster", "Birk", 855))
