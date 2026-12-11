"""Build the window-local character probe against the same debug core as the dev runner."""
import json
import platform
from pathlib import Path
import shutil
import time


def build(root, products, output, log, run, sources=None):
    includes = [products, products / 'Modules', root / 'Sources/CSQLiteVec/include',
                root / '.build/checkouts/GRDB.swift/Sources/GRDBSQLite',
                root / '.build/checkouts/ZIPFoundation/Sources/CZLib']
    objects = []
    for module in ['NyaEHCore', 'CSQLiteVec', 'GRDB', 'ZIPFoundation']:
        combined = products / (module + '.o')
        members = [combined] if combined.exists() else sorted((products / (module + '.build')).rglob('*.o'))
        if not members:
            raise RuntimeError(f'Missing compiled SwiftPM target {module} in {products}')
        objects.extend(members)
    if sources is None:
        sources = sorted((root / 'script/testing/character_hero').glob('*.swift'))
    run(['xcrun', 'swiftc', '-parse-as-library', '-target', platform.machine() + '-apple-macos26.0',
         *[arg for folder in includes if folder.exists() for arg in ['-I', folder]],
         '-F', products, '-framework', 'Sparkle', '-lsqlite3', '-lz',
         '-Xlinker', '-headerpad_max_install_names', *sources, *objects, '-o', output], log)


def finish(session, reports, running, probe=None):
    probe = probe or session.get('topicProbe', 'character-hero')
    if probe not in ('character-hero', 'unified-topic', 'topic-creators', 'creator-topics', 'topic-scroll', 'search-filters', 'search-covers', 'category-toolbar', 'management-toolbar', 'root-transitions', 'toolbar-resize'):
        raise ValueError('Unknown window probe')
    capture = Path(session['data']) / probe
    marker = capture / 'result.json'
    for tick in range(360):
        if marker.is_file():
            result = json.loads(marker.read_text())
            if result['session'] != session['id']:
                raise RuntimeError('Window probe session mismatch')
            if result.get('error'):
                raise RuntimeError(f"{result['error']} (retained session evidence: {capture})")
            destination = reports / (probe + '-' + session['id'])
            shutil.copytree(capture, destination)
            print(f'{probe} interactions and captures: {destination}', flush=True)
            return
        if tick % 8 == 0 and not running():
            raise RuntimeError(f'{probe} window closed before the probe finished; see {capture}')
        time.sleep(0.5)
    raise RuntimeError(f'{probe} probe timed out; see {capture}')
