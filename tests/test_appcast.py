from pathlib import Path
import importlib.util
import unittest

spec = importlib.util.spec_from_file_location('appcast', Path(__file__).parents[1] / 'scripts/appcast.py')
appcast = importlib.util.module_from_spec(spec)
spec.loader.exec_module(appcast)


def feed(build, channel=''):
    tag = f'<sparkle:channel>{channel}</sparkle:channel>' if channel else ''
    return ('<?xml version="1.0"?><!-- sparkle-sign-warning:\nIMPORTANT\n--><rss>\n    <channel>\n'
            f'        <item>\n            <sparkle:version>{build}</sparkle:version>{tag}\n        </item>\n'
            '    </channel>\n</rss><!-- sparkle-signatures:\nedSignature: abc\nlength: 9\n-->\n')


def release(tag, when, prerelease=False, draft=False):
    return {'tag_name': tag, 'published_at': when, 'prerelease': prerelease, 'draft': draft}


class AppcastTests(unittest.TestCase):
    def test_pick(self):
        found = [release('v2026.12.30', '2026-12-30'), release('v2026.12.29', '2026-12-29'),
                 release('v2026.12.31-test.18', '2026-12-31', True),
                 release('v2026.12.31-test.9', '2026-12-28', True),
                 release('v2027.1.1', None, draft=True)]
        self.assertEqual(appcast.pick(found), ('v2026.12.30', 'v2026.12.31-test.18'))
        self.assertEqual(appcast.pick(found[:2]), ('v2026.12.30', ''))

    def test_a_wrongly_marked_release_is_ignored(self):
        found = [release('v2026.12.30', '2026-12-30'), release('v2026.12.31-test.18', '2026-12-31'),
                 release('v2026.12.31', '2026-12-31', True)]
        self.assertEqual(appcast.pick(found), ('v2026.12.30', ''))
        with self.assertRaises(SystemExit):
            appcast.pick(found[1:])

    def test_merge_adds_the_test_version_and_drops_the_old_signature(self):
        merged = appcast.merge(feed(17), feed(18, 'test'))
        self.assertEqual(appcast.builds(merged), [18, 17])
        self.assertEqual(merged.count('<sparkle:channel>test</sparkle:channel>'), 1)
        self.assertNotIn('sparkle-sign', merged)
        self.assertTrue(merged.endswith('</rss>'))

    def test_merge_leaves_out_a_test_version_the_release_has_passed(self):
        self.assertEqual(appcast.merge(feed(18), feed(18, 'test')), feed(18))

    def test_merge_refuses_a_test_version_without_its_channel(self):
        with self.assertRaises(SystemExit):
            appcast.merge(feed(17), feed(18))
        with self.assertRaises(SystemExit):
            appcast.merge(feed(17, 'test'), feed(18, 'test'))

    def test_check_build(self):
        both = appcast.merge(feed(17), feed(18, 'test'))
        appcast.check_build(both, 19)
        with self.assertRaises(SystemExit):
            appcast.check_build(both, 18)


if __name__ == '__main__':
    unittest.main()
