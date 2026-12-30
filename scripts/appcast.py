#!/usr/bin/env python3
"""Decide what the update feed holds, and put a test version beside the release.

Standard library only. generate_appcast makes each item; sign_update signs the result.
"""
import json
from pathlib import Path
import re
import sys

RELEASE = re.compile(r'v\d+\.\d+\.\d+')
TEST = re.compile(r'v\d+\.\d+\.\d+-test\.\d+')
CHANNEL = 'test'
ITEM = re.compile(r'[ \t]*<item>.*?</item>\n?', re.S)
SIGNING = re.compile(r'<!--\s*sparkle-sign(?:-warning|atures):.*?-->\n?', re.S)


def newest(releases, prerelease, pattern):
    found = [r for r in releases if not r['draft'] and r['prerelease'] == prerelease
             and pattern.fullmatch(r['tag_name'])]
    return max(found, key=lambda r: r['published_at'])['tag_name'] if found else ''


def pick(releases):
    """The newest release, and the newest test version or ''."""
    release = newest(releases, False, RELEASE)
    if not release:
        raise SystemExit('No published release to put in the feed')
    return release, newest(releases, True, TEST)


def builds(feed):
    return [int(b) for b in re.findall(r'<sparkle:version>(\d+)</sparkle:version>', feed)]


def one_item(feed, name):
    items = ITEM.findall(feed)
    if len(items) != 1 or len(builds(items[0])) != 1:
        raise SystemExit(f'Expected one item with a build number in the {name} feed')
    return items[0]


def merge(release_feed, test_feed):
    """The release feed with the test item first, unsigned. A test version that the release
    has caught up with is left out."""
    release, test = one_item(release_feed, 'release'), one_item(test_feed, 'test')
    if '<sparkle:channel>' in release:
        raise SystemExit('The release must not be on a channel')
    if f'<sparkle:channel>{CHANNEL}</sparkle:channel>' not in test:
        raise SystemExit('The test version is not on the test channel: everyone would get it')
    if builds(test)[0] <= builds(release)[0]:
        return release_feed
    return SIGNING.sub('', release_feed).replace(release, test + release, 1)


def check_build(feed, build):
    """Sparkle compares build numbers, so one that is not above the feed is never offered."""
    top = max(builds(feed), default=0)
    if build <= top:
        raise SystemExit(f'Build {build} is not above {top}, which is already published. '
                         'Raise CFBundleVersion in Info.plist.')


def main(args):
    if args == ['pick']:
        release, test = pick(json.load(sys.stdin))
        print(f'release={release}\ntest={test}')
    elif len(args) == 3 and args[0] == 'merge':
        path = Path(args[1])
        path.write_text(merge(path.read_text('utf-8'), Path(args[2]).read_text('utf-8')), 'utf-8')
    elif len(args) == 2 and args[0] == 'check-build':
        check_build(sys.stdin.read(), int(args[1]))
    else:
        raise SystemExit('Usage: appcast.py pick | merge FEED TEST_FEED | check-build BUILD')


if __name__ == '__main__':
    main(sys.argv[1:])
