#!/usr/bin/env python3
"""Compile actual iPhoneOS provider and SDK/shared owners with evolution on.
Only an isolated clone is patched. The normal product and the historical ABI
compatibility gates remain untouched; no trial framework is shipped.
"""
from pathlib import Path
import argparse, json, re, shutil, subprocess, tempfile, sys, hashlib
from audit_native_abi import OWNERS, collect_public
ROOT=Path(__file__).resolve().parents[1]


def run(args,cwd,log):
    with log.open('w') as f:
        subprocess.run(args,cwd=cwd,stdout=f,stderr=subprocess.STDOUT,check=True)


def main():
    parser=argparse.ArgumentParser(description=__doc__); parser.add_argument('evidence',type=Path); args=parser.parse_args()
    out=args.evidence.resolve(); out.mkdir(parents=True,exist_ok=False)
    if sys.platform!='darwin' or not shutil.which('xcodebuild'):
        (out/'BLOCKED.txt').write_text('Real Apple SDK required; not simulated.\n'); return 127
    if subprocess.check_output(['git','status','--porcelain'],cwd=ROOT): raise ValueError('clean committed source required')
    commit=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip()
    (out/'commit.txt').write_text(commit+'\n')
    with tempfile.TemporaryDirectory(prefix='derplay-abi-epoch-') as tmp:
        work=Path(tmp); clone=work/'source'
        run(['git','clone','--quiet','--no-checkout','--shared',str(ROOT),str(clone)],ROOT,out/'clone.log')
        run(['git','checkout','--quiet','--detach',commit],clone,out/'checkout.log')
        manifest=clone/'Modules/DerPlayIntegrationContracts/Package.swift'
        old=manifest.read_text(); needle='.target(name: "DerPlayIntegrationContracts")'
        if old.count(needle)!=1: raise ValueError('SDK target manifest changed; re-review trial')
        manifest.write_text(old.replace(needle,'.target(name: "DerPlayIntegrationContracts", swiftSettings: [.unsafeFlags(["-enable-library-evolution", "-emit-module-interface"])])'))
        (out/'trial-package.swift.txt').write_text(manifest.read_text())
        run(['python3','Tools/generate_project.py','--native-link','bundled','--abi-evolution-trial'],clone,out/'generate.log')
        run(['xcodebuild','-version'],clone,out/'xcode-version.txt')
        run(['xcodebuild','-project','TDSCarKit-NativeCandidate.xcodeproj','-scheme','CarWithinNativeUnit','-configuration','Release','-sdk','iphoneos','-destination','generic/platform=iOS','-derivedDataPath',str(work/'derived'),'CODE_SIGNING_ALLOWED=NO','CODE_SIGNING_REQUIRED=NO','-showBuildTimingSummary','build'],clone,out/'build.log')
        products=work/'derived/Build/Products/Release-iphoneos'
        owners={}
        for name in OWNERS:
            files=collect_public(name,products)
            public={rel:path for rel,path in files.items() if rel.endswith('.swiftinterface')}
            if not public: raise ValueError(f'missing trial public interface for {name}')
            for rel,path in public.items():
                if '-enable-library-evolution' not in path.read_text(): raise ValueError(f'non-resilient trial interface: {rel}')
            owners[name]={}
            for rel,path in files.items():
                destination=out/'interfaces'/name/rel; destination.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(path,destination)
                owners[name][rel]=hashlib.sha256(path.read_bytes()).hexdigest()
        warnings=[l for l in (out/'build.log').read_text(errors='replace').splitlines() if 'warning:' in l.lower() and ('library evolution' in l.lower() or 'binary compatibility' in l.lower())]
        (out/'summary.json').write_text(json.dumps({'commit':commit,'trialOnly':True,'publicEvidence':owners,'abiWarnings':warnings,'assessment':'new epoch compile evidence only; no claim about legacy binary replacement'},indent=2)+'\n')
        if warnings: raise ValueError('trial still has library-evolution warnings; see summary.json')
    print('PASS: actual iPhoneOS trial provider + both shared owner interfaces; no legacy compatibility certification')
    return 0

if __name__=='__main__': sys.exit(main())
