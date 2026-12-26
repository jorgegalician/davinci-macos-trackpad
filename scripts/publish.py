"""Publish an already pushed main commit. All GitHub writes happen in publish()."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET

REPO = 'jorgegalician/davinci-macos-trackpad'
URL = f'https://github.com/{REPO}'
FEED = URL + '/releases/latest/download/appcast.xml'
NS = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
BUNDLE_ID = 'com.resolvetrackpad.app'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def output(*cmd):
    return subprocess.check_output(cmd, text=True).strip()


def gh(*args):
    return output('gh', 'release', *args, '--repo', REPO)


def version(value):
    require(re.fullmatch(r'(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}', value, re.ASCII),
            f'Expected patch, minor, major or X.Y.Z, got {value!r}')
    return tuple(map(int, value.split('.')))


def bump(current, request):
    if current is None:
        version(request)
        return request
    major, minor, patch = version(current)
    result = {'patch': f'{major}.{minor}.{patch+1}', 'minor': f'{major}.{minor+1}.0',
              'major': f'{major+1}.0.0'}.get(request, request)
    require(version(result) > version(current), f'Version must exceed {current}')
    return result


def digest(path):
    with path.open('rb') as file:
        return 'sha256:' + hashlib.file_digest(file, 'sha256').hexdigest()


def download(url, path):
    subprocess.run(['curl', '-fsSL', '--proto', '=https', '--retry', '2',
                    '--max-time', '180', url, '-o', path], check=True)


def latest():
    """The live release, or None before the first one."""
    if not json.loads(gh('list', '--exclude-drafts', '--json', 'tagName')):
        return None
    return json.loads(gh('view', '--json', 'tagName,assets'))


def latest_tag():
    live = latest()
    return live and live['tagName']


def feed_version(xml, tag):
    channel = ET.parse(xml).getroot().find('channel')
    require(channel.findtext(NS + 'bundleIdentifier') == BUNDLE_ID,
            'Unexpected appcast identity')
    item, = channel.findall('item')
    current = item.findtext(NS + 'shortVersionString')
    number = item.findtext(NS + 'version')
    require('v' + current == tag and re.fullmatch('[1-9][0-9]*', number),
            'Appcast and latest release disagree')
    return current, int(number)


def preflight(head, old_tag, tag, dry):
    require(output('git', 'remote', 'get-url', 'origin') in
            (URL, URL+'.git', f'git@github.com:{REPO}.git'), 'Unexpected origin')
    refs = {ref: sha for sha, ref in (line.split() for line in output(
        'git', 'ls-remote', 'origin', 'refs/heads/main', 'refs/tags/v*').splitlines())}
    require(f'refs/tags/{tag}' not in refs, f'{tag} already exists')
    old = None
    if old_tag:
        old = refs.get(f'refs/tags/{old_tag}^{{}}') or refs.get(f'refs/tags/{old_tag}')
        require(old, f'Missing remote tag {old_tag}')
        subprocess.run(['git', 'merge-base', '--is-ancestor', old, head], check=True)
    require(output('git', 'rev-parse', 'HEAD') == head, 'HEAD changed during release')
    if not dry:
        # Compare commits rather than branch names, so a worktree at main can publish too.
        require(refs.get('refs/heads/main') == head, 'Push and sync main before publishing')
        require(not output('git', 'status', '--porcelain', '--untracked-files=all'),
                'Commit or set aside local changes before publishing')
        require(old != head, 'No new commits since the last release')
    return old


def check_assets(release, tag, head, hashes):
    require(release['isDraft'] and release['tagName'] == tag and
            release['targetCommitish'] == head, 'Wrong draft or target commit')
    require({a['name']: a['digest'] for a in release['assets']} == hashes,
            'Uploaded files differ from local release')


def check_live(tag, hashes, work):
    for delay in (0, 2, 5, 10, 20):
        time.sleep(delay)
        try:
            live = latest()
            require(live and live['tagName'] == tag and
                    {a['name']: a['digest'] for a in live['assets']} == hashes,
                    'GitHub latest release has not updated')
            for name in ('appcast.xml', f'ResolveTrackpad-{tag[1:]}.dmg'):
                url = FEED if name == 'appcast.xml' else f'{URL}/releases/download/{tag}/{name}'
                download(url, work / name)
                require(digest(work / name) == hashes[name], f'Public {name} differs')
            return
        except (ValueError, subprocess.CalledProcessError) as error:
            print(error, file=sys.stderr)
    raise ValueError(f'{tag} is published but public verification failed. Inspect it before retrying.')


def publish(head, previous, tag, assets, notes, work):
    hashes = {p.name: digest(p) for p in assets}
    preflight(head, previous, tag, False)
    require(latest_tag() == previous, 'Latest release changed during build')
    print(gh('create', tag, '--draft', '--target', head, '--title',
             f'ResolveTrackpad {tag[1:]}', '--notes-file', notes, *assets))
    draft = json.loads(gh('view', tag, '--json', 'assets,targetCommitish,isDraft,tagName'))
    check_assets(draft, tag, head, hashes)
    preflight(head, previous, tag, False)
    require(latest_tag() == previous, 'Latest release changed during upload')
    print(gh('edit', tag, '--draft=false', '--latest'))
    check_live(tag, hashes, work)
    print(f'Published and verified {URL}/releases/tag/{tag}')


def main():
    parser = argparse.ArgumentParser(description=__doc__, prog='scripts/publish.sh')
    parser.add_argument('version', help='patch, minor, major or X.Y.Z')
    parser.add_argument('--dry-run', action='store_true', help='Test and sign locally, allow uncommitted changes')
    args = parser.parse_args()
    head = output('git', 'rev-parse', 'HEAD')
    require(not any(r['isDraft'] for r in json.loads(gh('list', '--json', 'isDraft'))),
            'Inspect the existing draft release before publishing')
    live = latest()
    previous = live and live['tagName']
    Path('dist').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir='dist') as temp:
        work = Path(temp).resolve()
        current, number = None, 0
        if live:
            feed = work / 'appcast.xml'
            download(FEED, feed)
            require(any(a['name'] == feed.name and a['digest'] == digest(feed) for a in live['assets']),
                    'Public appcast differs from latest release')
            subprocess.run([Path(os.environ['SPARKLE_BIN'])/'sign_update', '--account',
                            os.environ['SPARKLE_ACCOUNT'], '--verify', feed], check=True)
            current, number = feed_version(feed, previous)
        new = bump(current, args.version)
        tag = 'v' + new
        old = preflight(head, previous, tag, args.dry_run)
        if old:
            changes = output('git', 'log', '--no-merges', '--format=- %s', f'{old}..{head}')
            changes = changes or f'Updates since {previous}'
            heading = f'## Changes since {previous}\n\n{changes}'
        else:
            changes = heading = 'First public release.'
        print(f'{previous or "No release"} → {tag}, build {number+1}\n{changes}')
        subprocess.run(['bash', 'scripts/verify.sh'], check=True)
        notes = work / 'notes.txt'
        notes.write_text(changes + '\n')
        directory = Path(tempfile.mkdtemp(prefix=tag+'-', dir='dist')).resolve()
        print(f'Local output: {directory}')
        subprocess.run(['bash', 'scripts/release.sh', new, str(number+1), notes], check=True,
                       env={**os.environ, 'RELEASE_DIR': str(directory)})
        folder = directory / new
        assets = [folder / f'ResolveTrackpad-{new}.dmg', folder / 'appcast.xml']
        if args.dry_run:
            print('Dry run complete. No GitHub changes.')
            return
        github_notes = work / 'notes.md'
        github_notes.write_text(
            f'[Download ResolveTrackpad {new}]({URL}/releases/download/{tag}/{assets[0].name})\n\n'
            f'{heading}\n\n'
            'Requires macOS 14 or later on Apple silicon or Intel, and DaVinci Resolve. '
            f'[Installation and first-launch instructions]({URL}/blob/{tag}/README.md#install)\n\n'
            f'DMG SHA-256 `{digest(assets[0]).split(":")[1]}`\n')
        publish(head, previous, tag, assets, github_notes, work)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f'Release stopped: {error}')
