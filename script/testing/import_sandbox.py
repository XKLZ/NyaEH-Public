"""Deliver one owned folder with LaunchServices, then relaunch without that grant."""
import json
import time
from pathlib import Path

from owned_files import atomic_json


def read_marker(session, name, timeout=45):
    folder = Path(session['data'])
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        for filename in ('import-sandbox-error.json', name):
            path = folder / filename
            if path.is_file():
                record = json.loads(path.read_text())
                if record['session'] != session['id']:
                    raise RuntimeError('Import bookmark probe session mismatch')
                if 'error' in record:
                    raise RuntimeError(record['error'])
                return record
        time.sleep(0.15)
    raise RuntimeError(f'Import bookmark probe timed out waiting for {name}')


def verify(session, run, stop, relaunch, reports):
    first_pid = session['process']['pid']
    # LaunchServices issues a document-open grant only for this registered synthetic folder.
    run(['open', '-a', session['app'], session['source']], session['log'])
    grant = read_marker(session, 'import-sandbox-grant.json')
    if grant.get('pid') != first_pid:
        raise RuntimeError('Folder grant was not delivered to the recorded QA process')
    stop()
    relaunch()
    result = read_marker(session, 'import-sandbox-result.json')
    if session['process']['pid'] == first_pid or result.get('pid') != session['process']['pid']:
        raise RuntimeError('Import bookmark attestation requires a fresh QA process')
    keys = ('rawReadDenied', 'resolvedSecurityScope', 'webinfoMatched', 'draftOnly', 'changedSourceRejected',
            'sourceValidated', 'committed')
    if not all(result.get(key) is True for key in keys):
        raise RuntimeError('Incomplete sandbox import attestation')
    atomic_json(reports / ('import-sandbox-' + session['id'] + '.json'), dict(grant=grant, result=result))
