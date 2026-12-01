"""Read-only macOS inspection of a locally available signed app; no upload or signing."""
import argparse
import plistlib
import subprocess
import sys
from pathlib import Path

KEY = 'com.apple.developer.networking.wifi-info'

def classify(data):
    if not isinstance(data, dict):
        return 'unknown'
    return 'present' if data.get(KEY) is True else 'absent'

def inspect(app):
    if sys.platform != 'darwin' or not app.is_dir() or app.suffix != '.app':
        return 'unknown'
    try:
        verified = subprocess.run(['codesign','--verify',str(app)],capture_output=True,timeout=30)
        if verified.returncode:
            return 'unknown'
        result = subprocess.run(['codesign','-d','--entitlements','-',str(app)],capture_output=True,timeout=30)
        if result.returncode:
            return 'unknown'
        return classify(plistlib.loads(result.stdout))
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.TimeoutExpired):
        return 'unknown'

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app',type=Path,help='Extracted locally available signed .app (not unsigned CI artifact)')
    args=parser.parse_args()
    status=inspect(args.app)
    print('Wi-Fi information entitlement:',status)
    print('This does not verify device installation, profile authorization or location permission.')
    return {'present':0,'absent':1,'unknown':2}[status]

if __name__=='__main__':
    sys.exit(main())
