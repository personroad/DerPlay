#!/usr/bin/env python3
"""Build two SDK revisions in an explicit resilient ABI trial epoch.
This does not certify previously shipped, non-resilient iPhoneOS binaries.
"""
from pathlib import Path
import argparse, hashlib, json, os, shutil, subprocess, tempfile

ROOT = Path(__file__).resolve().parents[1]
MODULE = 'DerPlayIntegrationContracts'
SOURCES = f'Modules/{MODULE}/Sources/{MODULE}'
BASE = '588bd1ee3b4a0effeff49613f34d0f4c15dc2079'
CLIENT = '''import Foundation
import DerPlayIntegrationContracts
@main struct Consumer {
    static func main() {
        let id = ProjectionModeID("trial")
        precondition(id.rawValue == "trial")
        let descriptor = ProviderDescriptor(id: "trial", version: "1", sdkMajor: 1, capabilities: [.projectionSource])
        precondition(descriptor.id == id.rawValue && descriptor.capabilities.contains(.projectionSource))
        let sample = VehicleDataSample(observedAt: Date(timeIntervalSinceReferenceDate: 1), voltage: 48, stateOfCharge: 75)!
        precondition(sample.voltage == 48 && sample.stateOfCharge == 75)
        let packet = ProjectionAudioPacket(data: Data([1, 2, 3]), format: "trial", presentationTimeNanoseconds: 42)
        precondition(packet.data.count == 3 && packet.presentationTimeNanoseconds == 42)
        print("PASS: actual SDK public values, initializer, enum, protocol descriptors and audio packet")
    }
}
'''

def digest(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def git(*args): return subprocess.check_output(['git', *args], cwd=ROOT)
def run(args, log, env=None):
    with log.open('w') as f:
        subprocess.run(args, cwd=ROOT, stdout=f, stderr=subprocess.STDOUT, check=True, env=env)


def main():
    p=argparse.ArgumentParser(description=__doc__); p.add_argument('evidence',type=Path); args=p.parse_args()
    out=args.evidence.resolve(); out.mkdir(parents=True,exist_ok=False)
    run(['swiftc','--version'],out/'swift-version.txt')
    ext='dylib' if os.uname().sysname=='Darwin' else 'so'
    digester=['xcrun','swift-api-digester'] if ext=='dylib' else ['swift-api-digester']
    dynamic=f'lib{MODULE}.{ext}'
    with tempfile.TemporaryDirectory(prefix='derplay-sdk-abi-') as tmp:
        work=Path(tmp); old=work/'old'; new=work/'new'; old.mkdir(); new.mkdir()
        previous=old/'source'; previous.mkdir()
        paths=git('ls-tree','-r','--name-only',BASE,'--',SOURCES).decode().splitlines()
        for path in paths:
            if path.endswith('.swift'): (previous/Path(path).name).write_bytes(git('show',f'{BASE}:{path}'))
        current=list((ROOT/SOURCES).glob('*.swift'))
        before=sorted(previous.glob('*.swift'))
        assert before and current
        if {p.name:digest(p) for p in before} == {p.name:digest(p) for p in current}:
            raise ValueError('SDK source revisions must differ')
        for label,folder,files in [('old',old,before),('new',new,sorted(current))]:
            flags=['-Xlinker','-install_name','-Xlinker',f'@rpath/{dynamic}'] if ext=='dylib' else []
            interface=folder/f'{MODULE}.swiftinterface'
            run(['swiftc','-swift-version','5','-O','-enable-library-evolution','-emit-library','-emit-module','-module-name',MODULE,'-emit-module-path',str(folder/f'{MODULE}.swiftmodule'),'-emit-module-interface-path',str(interface),'-o',str(folder/dynamic),*flags,*map(str,files)],out/f'{label}-build.log')
            assert '-enable-library-evolution' in interface.read_text()
            shutil.copy2(interface,out/f'{label}.swiftinterface')
            for kind in ('api','abi'):
                run([*digester,'-dump-sdk',*(['-abi'] if kind=='abi' else []),'-abort-on-module-fail','-avoid-location','-avoid-tool-args','-module',MODULE,'-I',str(folder),'-o',str(out/f'{label}-{kind}.json')],out/f'{label}-{kind}.log')
        if digest(old/dynamic) == digest(new/dynamic):
            raise ValueError('SDK binary revisions must differ')
        for kind in ('api','abi'):
            run([*digester,'-diagnose-sdk',*(['-abi','-error-on-abi-breakage'] if kind=='abi' else []),'-baseline-path',str(out/f'old-{kind}.json'),'-module',MODULE,'-I',str(new),'-abort-on-module-fail'],out/f'{kind}-comparison.log')
        client=work/'Client.swift'; client.write_text(CLIENT)
        results={}
        for label,folder in [('old',old),('new',new)]:
            executable=work/f'{label}-client'
            run(['swiftc','-swift-version','5','-O','-parse-as-library','-I',str(folder),'-L',str(folder),f'-l{MODULE}',str(client),'-o',str(executable)],out/f'{label}-client-build.log')
            original=digest(executable)
            for liblabel,libfolder in [('old',old),('new',new)]:
                env=dict(os.environ,LD_LIBRARY_PATH=str(libfolder),DYLD_LIBRARY_PATH=str(libfolder))
                run([str(executable)],out/f'{label}-client-{liblabel}-sdk.log',env)
                assert digest(executable)==original
                results[f'{label}Client_{liblabel}SDK']={'clientSHA256':original,'sdkSHA256':digest(libfolder/dynamic),'passed':True}
        # New API is deliberately tested separately: a new client using an
        # added symbol is not promised to run on an older SDK.
        epoch_client=work/'EpochClient.swift'
        epoch_client.write_text('import DerPlayIntegrationContracts\nprint(IntegrationABIEpoch.current)\n')
        epoch_executable=work/'epoch-client'
        run(['swiftc','-swift-version','5','-O','-I',str(new),'-L',str(new),f'-l{MODULE}',str(epoch_client),'-o',str(epoch_executable)],out/'epoch-client-build.log')
        run([str(epoch_executable)],out/'epoch-client-new-sdk.log',dict(os.environ,LD_LIBRARY_PATH=str(new),DYLD_LIBRARY_PATH=str(new)))
        if (out/'epoch-client-new-sdk.log').read_text().strip() != '1':
            raise ValueError('new epoch API did not return 1')
        data={'baselineCommit':BASE,'workingSourceCommit':git('rev-parse','HEAD').decode().strip(),'baselineSourceSHA256':{p.name:digest(p) for p in before},'currentSourceSHA256':{p.name:digest(p) for p in current},'trialEpoch':'1: distinct source revisions recompiled with library evolution, same host toolchain; common API only, not historical shipped binary compatibility','newEpochAPIValidated':True,'results':results}
        (out/'summary.json').write_text(json.dumps(data,indent=2)+'\n')
    print('PASS: resilient SDK API/ABI digester and two clients x two trial SDK builds; Apple iPhoneOS and legacy ABI migration remain separate')

if __name__=='__main__': main()
