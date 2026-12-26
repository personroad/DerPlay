#!/usr/bin/env python3
"""Check required attribution files and reject private paths in tracked delivery."""
from pathlib import Path
import subprocess
ROOT = Path(__file__).resolve().parents[1]
REQUIRED = ('LICENSE','THIRD_PARTY_NOTICES.txt','LICENSES/GPL-3.0.txt','LICENSES/KoveMirror-MIT.txt','LICENSES/maibms-MIT.txt','ThirdParty/BigInt-LICENSE.md','App/Protocols/EasyConn/Core/LICENSE','App/Protocols/EasyConn/Core/NOTICE')
def verify(root=ROOT):
    for name in REQUIRED:
        if not (root/name).is_file() or not (root/name).stat().st_size:
            raise ValueError('Missing attribution: '+name)
    paths = subprocess.check_output(['git','ls-files','-z'],cwd=root).decode().split('\0')
    for name in paths:
        parts = Path(name).parts
        if any(p.lower() in {'.local','private','private-evidence','private-spec','__pycache__','mfi','offline-mfi','identityimport'} for p in parts) or Path(name).name.lower() in {'start-here.md','handover.md','deployment-state.json'} or name.lower().endswith(('.p12','.p8','.pk8','.mobileprovision','.provisionprofile','.pyc','.bundle')):
            raise ValueError('Prohibited delivery path: '+name)
    print('PASS: required attribution files and tracked-path privacy checks (not legal certification)')
if __name__ == '__main__': verify()
