import unittest

from monoxide_picks import backgrounds_for


class BackgroundPicksTest(unittest.TestCase):
    def test_every_background_when_none_is_asked_for_or_too_many(self):
        self.assertEqual(list(range(14)), backgrounds_for(7, 14, None))
        self.assertEqual(list(range(14)), backgrounds_for(7, 14, 14))
        self.assertEqual(list(range(4)), backgrounds_for(0, 4, 9))

    def test_an_alarm_gets_the_asked_number_of_different_backgrounds(self):
        for alarm in range(30):
            picked = backgrounds_for(alarm, 14, 5)
            self.assertEqual(5, len(picked))
            self.assertEqual(5, len(set(picked)))
            self.assertTrue(all(0 <= index < 14 for index in picked))

    def test_over_the_thirty_alarms_every_background_is_used_about_as_often(self):
        uses = [0] * 14
        for alarm in range(30):
            for index in backgrounds_for(alarm, 14, 5):
                uses[index] += 1
        self.assertEqual(150, sum(uses))
        self.assertGreaterEqual(min(uses), 9)
        self.assertLessEqual(max(uses), 12)

    def test_the_same_alarm_always_gets_the_same_backgrounds(self):
        self.assertEqual(backgrounds_for(11, 14, 5), backgrounds_for(11, 14, 5))

    def test_neighbouring_alarms_do_not_share_all_their_backgrounds(self):
        self.assertNotEqual(set(backgrounds_for(0, 14, 5)), set(backgrounds_for(1, 14, 5)))


if __name__ == "__main__":
    unittest.main()
