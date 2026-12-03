#!/usr/bin/env python3
# ============================================================================
# FILE:        scripts/weekly_delivery.py
# PURPOSE:     Capture exact sequential weekly source patches without changing the Git index.
# OWNER:       Platform & Operations
# SINCE:       week-29
# RELATED:     context.md, docs/remaining-weeks-implementation-plan.md
# NOTES:
#   - Baseline state is private ignored delivery data; credentials and runtime outputs are excluded.
#   - Every patch is applied to a temporary clean source tree and checked byte-for-byte.
#   - This tool never commits, tags, stages, pushes, or deploys.
# ============================================================================
"""Generate independently reviewable weekly milestones, including shared-file versions."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DELIVERY = ROOT / '.runtime/delivery/weeks29-34'


def read_state(name):
    return {path: base64.b64decode(value) for path, value in json.loads((DELIVERY / name).read_text()).items()}


def write_state(name, source):
    (DELIVERY / name).write_text(json.dumps({path: base64.b64encode(value).decode() for path, value in source.items()}))


def working_files():
    names = subprocess.check_output(['git', 'ls-files', '-co', '--exclude-standard', '-z'], cwd=ROOT).split(b'\0')
    return {name.decode(): (ROOT / name.decode()).read_bytes() for name in names
            if name and (ROOT / name.decode()).is_file() and not name.decode().startswith(('.runtime/', 'target/'))
            and '/__pycache__/' not in name.decode() and not name.decode().endswith('.pyc')}


def populate(directory, files):
    for name, data in files.items():
        target = directory / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)


def snapshot(week):
    before_working = f'week-{week}-before-working.json'
    before_source = f'week-{week}-before-source.json'
    latest_file = DELIVERY / 'latest-week.txt'
    if latest_file.exists() and int(latest_file.read_text()) > week:
        raise RuntimeError('Cannot rewrite an earlier milestone after advancing')
    if not (DELIVERY / before_source).exists():
        write_state(before_source, read_state('source-state.json'))
        write_state(before_working, read_state('last-working.json'))
    previous_working = read_state(before_working)
    previous_source = read_state(before_source)
    current = working_files()
    ownership = DELIVERY / f'week-{week}-owned.txt'
    if not ownership.exists():
        raise RuntimeError('Explicit per-week ownership list required; never collect arbitrary concurrent user changes')
    owned = set(ownership.read_text().splitlines())
    changed = {name for name in owned if current.get(name) != previous_source.get(name)}
    # New packages must include required documentation even when an old untracked stub existed.
    for name in list(changed):
        if name.endswith('.java'):
            parent = (ROOT / name).parent
            while parent != ROOT and str(parent).startswith(str(ROOT / 'src')):
                package = parent / 'package-info.java'
                relative = str(package.relative_to(ROOT))
                if package.is_file() and relative not in previous_source:
                    changed.add(relative)
                parent = parent.parent
    manifest = f'docs/evidence/week{week}/commit-files.txt'
    changed.add(manifest)
    (ROOT / manifest).parent.mkdir(parents=True, exist_ok=True)
    (ROOT / manifest).write_text('\n'.join(sorted(changed)) + '\n')
    current = working_files()
    after = dict(previous_source)
    for name in changed:
        if name in current:
            after[name] = current[name]
        else:
            after.pop(name, None)
    with tempfile.TemporaryDirectory(prefix='fraud-week-patch-') as temporary:
        temp = Path(temporary)
        before_dir, after_dir = temp / 'a', temp / 'b'
        before_dir.mkdir(); after_dir.mkdir()
        populate(before_dir, previous_source); populate(after_dir, after)
        diff = subprocess.run(['git', 'diff', '--no-index', '--binary', 'a', 'b'], cwd=temp, capture_output=True)
        if diff.returncode not in (0, 1):
            raise RuntimeError(diff.stderr.decode())
        lines = diff.stdout.splitlines(keepends=True)
        patch = b''.join(line.replace(b'a/a/', b'a/').replace(b'a/b/', b'a/').replace(b'b/b/', b'b/').replace(b'b/a/', b'b/')
                         if line.startswith((b'diff --git ', b'--- ', b'+++ ', b'rename ')) else line for line in lines)
        output = DELIVERY / f'week-{week}.patch'
        output.write_bytes(patch)
        review = temp / 'review'; review.mkdir(); populate(review, previous_source)
        subprocess.run(['git', 'apply', '--check', str(output)], cwd=review, check=True)
        subprocess.run(['git', 'apply', str(output)], cwd=review, check=True)
        for name, data in after.items():
            if (review / name).read_bytes() != data:
                raise RuntimeError(f'Patch failed reconstruction: {name}')
        removed = previous_source.keys() - after.keys()
        if any((review / name).exists() for name in removed):
            raise RuntimeError('Patch failed deletion reconstruction')
    # Generated review trees contain only committed baseline plus selected weekly changes.
    review_source = DELIVERY / f'week-{week}-source'
    if review_source.exists():
        import shutil
        shutil.rmtree(review_source)
    review_source.mkdir()
    populate(review_source, after)
    latest_file.write_text(str(week))
    write_state('source-state.json', after)
    write_state('last-working.json', current)
    hashes = {name: hashlib.sha256(after[name]).hexdigest() for name in sorted(changed) if name in after}
    (DELIVERY / f'week-{week}-source-hashes.json').write_text(json.dumps(hashes, indent=2) + '\n')
    print(f'Week {week}: {len(changed)} files; validated sequential patch: {output}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('week', type=int, choices=range(29, 35))
    snapshot(parser.parse_args().week)
