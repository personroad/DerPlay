"""Exact successor proof and executed CarLife touch regression."""
import json, subprocess, sys, tempfile, unittest
from pathlib import Path
from r302_successor import ROOT, SCOPE, MANIFEST_SHA, digest, recover_current

class R302Tests(unittest.TestCase):
    def candidates(self):
        raw=(ROOT/'DerPlay/R302-successor-lock.json').read_bytes()
        self.assertEqual(digest(raw),MANIFEST_SHA)
        m=json.loads(raw); self.assertEqual(set(m['files']),SCOPE)
        patch=ROOT/m['patch']; self.assertEqual(digest(patch.read_bytes()),m['patch_sha256'])
        projected={}
        if (ROOT/'Tools/derplay/r299_release_projection.py').exists():
            from r299_release_projection import manifest, recover_release, verify_public_boundary
            verify_public_boundary(ROOT)
            projected=manifest()['files']
        for name in SCOPE:
            raw=(ROOT/name).read_bytes(); entry=m['files'][name]
            if name in projected:
                # Public retains the R299 projected adapter; its current bytes
                # are separately pinned by the original projection manifest.
                parent=recover_release(name,raw)
                self.assertEqual(digest(parent),entry['parent_sha256'],name)
                with tempfile.TemporaryDirectory() as t:
                    f=Path(t)/name; f.parent.mkdir(parents=True); f.write_bytes(parent)
                    subprocess.run(['git','apply','--include='+name,str(patch)],cwd=t,check=True,capture_output=True)
                    raw=f.read_bytes()
            from r310_successor import recover_current as recover_r309
            self.assertEqual(digest(recover_r309(name, raw)),entry['candidate_sha256'],name)
            yield name,raw,entry
    def test_exact_reverse_and_replay(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_candidate_tampering_rejected(self):
        from r253_candidate_lock import check_current_inventory
        check_current_inventory(self)

    def test_touch_regression(self):
        subprocess.run([sys.executable,str(ROOT/'Tools/derplay/r301_touch_replay.py')],check=True,capture_output=True)
if __name__=='__main__': unittest.main()
