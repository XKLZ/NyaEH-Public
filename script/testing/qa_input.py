"""Keep a QA host's synthetic input inside its own AppKit responder chain."""
import re
import subprocess
from pathlib import Path


# Check both Swift overlay spellings and the C symbols imported by a staged host.
SYSTEM_INPUT = re.compile(
    r'\b(?:CGEvent(?:TapCreate\w*|TapPostEvent|Post\w*)|CG(?:Request|Preflight)PostEventAccess'
    r'|CGWarpMouseCursorPosition|CGDisplayMoveCursorToPoint|CGAssociateMouseAndMouseCursorPosition'
    r'|AXIsProcessTrusted\w*|AXUIElement\w+|IOHID(?:PostEvent|RequestAccess)|AESendMessage)\b'
    r'|\.(?:postToP(?:id|SN)|tapPostEvent|tapCreate)\s*\('
    r'|\.post\s*\(\s*tap\s*:|\baddGlobalMonitorForEvents\b'
)


def check(text, origin):
    match = SYSTEM_INPUT.search(text)
    if match:
        raise RuntimeError(f'QA input must stay in its own window: {origin}: {match[0]}')


def check_sources(root=Path(__file__).resolve().parents[2]):
    testing = root / 'script/testing'
    sources = [root / 'script/verify.sh', testing / 'verify.py', testing / 'host.swift',
               testing / 'character_hero.py', testing / 'ImportSandbox.swift', testing / 'import_sandbox.py',
               *sorted((testing / 'character_hero').glob('*.swift')),
               *sorted((testing / 'import_review').glob('*.swift')),
               *sorted((testing / 'search_filters').glob('*.swift'))]
    for source in sources:
        check(source.read_text(), source.relative_to(root))


def check_binary(binary):
    imports = subprocess.check_output(['xcrun', 'nm', '-uj', str(Path(binary))], text=True)
    check('\n'.join(line.lstrip('_') for line in imports.splitlines()), binary)
