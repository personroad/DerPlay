#!/usr/bin/env python3
"""Exercise actual pinned snapshots and explicit synthetic upgrade failure paths."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile
import unittest
from upstream_provenance import archive_files, declarations, delta, digest, review, source_record, unresolved_declarations
from audit_upstream_sync import file_map, DEFAULT_EXCLUDES

ROOT=Path(__file__).resolve().parents[1]

class ProvenanceTests(unittest.TestCase):
    def test_declaration_gate_is_separate_from_file_disposition(self):
        summary = dict(ambiguousSwiftDeclarations=0, unmappedSwiftDeclarations=0, staleSwiftLinks=0,
                       candidateAmbiguousSwiftDeclarations=0, candidateUnmappedSwiftDeclarations=0, candidateStaleSwiftLinks=0,
                       pendingDecisions=1)
        self.assertEqual(unresolved_declarations(summary), 0)
        for key in list(summary)[:-1]:
            with self.subTest(key=key):
                changed = dict(summary, **{key: 1})
                self.assertEqual(unresolved_declarations(changed), 1)

    def test_inline_main_actor_anchor(self):
        self.assertEqual(declarations(b'    @MainActor static func routeProjection() {}\n')[0]['name'], 'routeProjection')

    def test_moved_split_renamed_symbols_and_deletion(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            a='Modules/Transport/Socket.swift'; b='Modules/Core/Lease.swift'; old='App/Socket.swift'
            for path,data in [(a,'final class Socket {\n func receive() {}\n}\n'),(b,'struct SourceLease {\n func release() {}\n}\n')]:
                dest=root/path;dest.parent.mkdir(parents=True,exist_ok=True);dest.write_text(data)
            base={old:b'class Socket {\n func receive() {}\n}\nstruct OldLease {\n func release() {}\n}\n'}
            new={old:base[old]+b'func newMethod() {}\n','Modules/New.swift':b'struct Added {}\n'}
            routes={old:{'destinations':[a,b],'reason':'fixture split','symbolAliases':{'OldLease':'SourceLease'}}}
            rows=review(root,base,new,routes,'base','new',{})
            by={r['path']:r for r in rows}; record=by[old]['mapping']
            self.assertEqual(set(by),{old,'Modules/New.swift'})
            self.assertEqual({d['path'] for d in record['destinations']},{a,b})
            sym={s['name']:s for s in record['symbols']}
            self.assertEqual(sym['OldLease']['candidates'][0]['path'],b)
            self.assertEqual(sym['receive']['candidates'][0]['path'],a)
            self.assertEqual(sym['newMethod']['status'],'unmapped')
            self.assertEqual(by[old]['disposition'],'pending')
            self.assertEqual(review(root,base,{},routes,'base','new',{})[0]['change'],'deleted')
            self.assertIn(a,file_map(root,DEFAULT_EXCLUDES))
            (root/a).unlink()
            with self.assertRaisesRegex(ValueError,'stale source-map'):
                source_record(root,old,base[old],routes,'base')

    def test_exact_declaration_signature_disambiguates_overloads(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            first='Modules/First.swift'; second='Modules/Second.swift'; origin='App/Legacy.swift'
            for path, text in [(first, 'func send(_ data: Data) {}\n'),
                               (second, 'func send(_ text: String) {}\n')]:
                target=root/path; target.parent.mkdir(parents=True, exist_ok=True); target.write_text(text)
            raw=b'func send(_ data: Data) {}\n'
            routes={origin:{'destinations':[first,second], 'reason':'overload fixture'}}
            result=source_record(root,origin,raw,routes,'base')['symbols'][0]
            self.assertEqual(result['status'],'candidate')
            self.assertEqual([(c['path'],c['declaration']) for c in result['candidates']],
                             [(first,'func send(_ data: Data) {}')])

    def test_signature_mismatch_keeps_ambiguous_candidates_for_review(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            first='Modules/First.swift'; second='Modules/Second.swift'; origin='App/Legacy.swift'
            for path, text in [(first, 'func send(_ payload: Data) {}\n'),
                               (second, 'func send(_ value: Data) {}\n')]:
                target=root/path; target.parent.mkdir(parents=True, exist_ok=True); target.write_text(text)
            raw=b'func send(_ data: Data) {}\n'
            routes={origin:{'destinations':[first,second], 'reason':'renamed parameter fixture'}}
            result=source_record(root,origin,raw,routes,'base')['symbols'][0]
            self.assertEqual(result['status'],'ambiguous')
            self.assertEqual({c['path'] for c in result['candidates']},{first,second})

    def test_reviewed_split_method_links_require_current_hashes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); old='App/Old.swift'; new='Modules/Flow.swift'
            raw=b'func send() {}\n'; target=b'func reserve() {}\nfunc complete() {}\n'
            (root/'Modules').mkdir(); (root/new).write_bytes(target)
            reviewed={'originCommit':'base','originSHA256':digest(raw),'originLine':1,'originDeclaration':'func send() {}',
                      'targets':[{'path':new,'declaration':d,'sha256':digest(target)} for d in ['func reserve() {}','func complete() {}']],
                      'reason':'reviewed split fixture'}
            routes={old:{'destinations':[new],'reviewedSymbols':[reviewed]}}
            self.assertEqual(source_record(root,old,raw,routes,'base')['symbols'][0]['status'],'reviewed-link')
            self.assertEqual(len(source_record(root,old,raw,routes,'base')['symbols'][0]['candidates']),2)
            (root/new).write_bytes(target+b'// edit\n')
            self.assertEqual(source_record(root,old,raw,routes,'base')['symbols'][0]['status'],'review-stale')
            self.assertEqual(source_record(root,old,raw,routes,'new')['symbols'][0]['status'],'unmapped')

    def test_reviewed_duplicate_declaration_requires_exact_line_and_hash(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); old='Old.swift'; new='New.swift'
            raw=b'func stop() {}\n'
            target=b'class First {\n func stop() {}\n}\nclass Second {\n func stop() {}\n}\n'
            (root/new).write_bytes(target)
            link={'originCommit':'base','originSHA256':digest(raw),'originLine':1,
                  'originDeclaration':'func stop() {}','reason':'reviewed second type',
                  'targets':[{'path':new,'declaration':'func stop() {}','sha256':digest(target)}]}
            routes={old:{'destinations':[new],'reviewedSymbols':[link]}}
            def record(): return source_record(root,old,raw,routes,'base')['symbols'][0]
            self.assertEqual(record()['status'],'review-stale')
            link['targets'][0]['line']=5
            self.assertEqual(record()['status'],'reviewed-link')
            self.assertEqual(record()['candidates'][0]['line'],5)
            for invalid in (4,0,True,'5'):
                link['targets'][0]['line']=invalid
                self.assertEqual(record()['status'],'review-stale')
            link['targets'][0]['line']=5
            (root/new).write_bytes(target+b'// edited\n')
            self.assertEqual(record()['status'],'review-stale')

    def test_origin_specific_route_and_retired_symbol(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); old='Old.swift'; new='Memory.swift'
            base=b'func currentMemory() {}\nfunc unused() {}\n'
            candidate=b'func newMethod() {}\n'
            (root/old).write_bytes(candidate); (root/new).write_bytes(b'func footprint() {}\n')
            origin=lambda line,decl: dict(originCommit='base',originSHA256=digest(base),originLine=line,originDeclaration=decl,reason='fixture review')
            link=dict(origin(1,'func currentMemory() {}'),targets=[{'path':new,'sha256':digest((root/new).read_bytes()),'declaration':'func footprint() {}'}])
            retired=dict(origin(2,'func unused() {}'),reviewedFileSHA256=digest(candidate))
            routes={old:{'destinations':[], 'originDestinations':{'base':[new]}, 'reviewedSymbols':[link], 'retiredSymbols':[retired]}}
            original=source_record(root,old,base,routes,'base')
            self.assertEqual([d['status'] for d in original['symbols']],['reviewed-link','reviewed-retired'])
            self.assertEqual(source_record(root,old,candidate,routes,'new')['status'],'identical')
            (root/old).write_bytes(candidate+b'// edited\n')
            self.assertEqual(source_record(root,old,base,routes,'base')['symbols'][1]['status'],'review-stale')
            (root/old).write_bytes(candidate+b'func unused() {}\n')
            retired['reviewedFileSHA256']=digest((root/old).read_bytes())
            self.assertEqual(source_record(root,old,base,routes,'base')['symbols'][1]['status'],'review-stale')

    def test_review_binds_previous_only_mapped_destinations(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); old='Old.swift'; moved='Memory.swift'
            base={old:b'func old() {}\n'}; candidate={old:b'func new() {}\n'}
            (root/old).write_bytes(candidate[old]); (root/moved).write_bytes(b'func old() {}\n')
            (root/'review.md').write_bytes(b'evidence')
            routes={old:{'destinations':[], 'originDestinations':{'base':[moved]}}}
            entry=dict(beforeSHA256=digest(base[old]),afterSHA256=digest(candidate[old]),
                       destinationHashes={old:digest(candidate[old])},decision='direct-sync',reason='reviewed fixture',
                       evidence=[{'path':'review.md','sha256':digest(b'evidence')}])
            def row(): return review(root,base,candidate,routes,'base','new',{old:entry})[0]
            self.assertEqual(row()['disposition'],'pending')
            self.assertEqual(row().get('previousOnlyDestinationHashes'),{moved:digest((root/moved).read_bytes())})
            entry['previousOnlyDestinationHashes']={moved:digest((root/moved).read_bytes())}
            self.assertEqual(row()['disposition'],'direct-sync')
            (root/moved).write_bytes(b'func changed() {}\n')
            self.assertEqual(row()['disposition'],'pending')

    def test_decision_bound_to_current_bytes_and_evidence(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);p=root/'a.swift';p.write_bytes(b'new');e=root/'review.md';e.write_bytes(b'evidence')
            base={'a.swift':b'old'};candidate={'a.swift':b'new'}
            entry=dict(beforeSHA256=digest(b'old'),afterSHA256=digest(b'new'),
                       destinationHashes={'a.swift':digest(b'new')},decision='direct-sync',reason='reviewed fixture',
                       evidence=[{'path':'review.md','sha256':digest(b'evidence')}])
            ledger={'a.swift':entry}
            def status():return review(root,base,candidate,{},'base','new',ledger)[0]['disposition']
            self.assertEqual(status(),'direct-sync')
            p.write_bytes(b'changed');self.assertEqual(status(),'pending')
            p.write_bytes(b'new');e.write_bytes(b'changed');self.assertEqual(status(),'pending')
            e.write_bytes(b'evidence');entry['afterSHA256']=digest(b'other');self.assertEqual(status(),'pending')
            entry['afterSHA256']=digest(b'new');p.write_bytes(b'other');entry['destinationHashes']={'a.swift':digest(b'other')}
            self.assertEqual(status(),'pending') # cannot claim direct sync for different bytes

    def test_candidate_archive_rejects_empty_and_file_directory_collision(self):
        with tempfile.TemporaryDirectory() as tmp:
            candidate=Path(tmp)/'candidate.zip'
            with zipfile.ZipFile(candidate,'w') as z:
                z.writestr('CarWithin-fixture/',b'')
            with self.assertRaisesRegex(ValueError,'empty source archive'):
                archive_files(candidate)
            with zipfile.ZipFile(candidate,'w') as z:
                z.writestr('CarWithin-fixture/App',b'file')
                z.writestr('CarWithin-fixture/App/Source.swift',b'content')
            with self.assertRaisesRegex(ValueError,'file/directory collision'):
                archive_files(candidate)

    def test_candidate_archive_rejects_non_regular_and_unsafe_directory_entries(self):
        import stat
        with tempfile.TemporaryDirectory() as tmp:
            candidate=Path(tmp)/'candidate.zip'
            for invalid in ('../escape/', 'App/Source.swift/', 'App/Link.swift'):
                with zipfile.ZipFile(candidate,'w') as z:
                    z.writestr('App/Source.swift',b'content')
                    if invalid.endswith('/'):
                        z.writestr(invalid,b'')
                    else:
                        link=zipfile.ZipInfo(invalid)
                        link.create_system=3
                        link.external_attr=(stat.S_IFLNK | 0o777)<<16
                        z.writestr(link,b'Source.swift')
                with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                    archive_files(candidate)

    def test_actual_snapshots_and_candidate_gate(self):
        manifest=json.loads((ROOT/'Upstream/manifest.json').read_text()); base=ROOT/manifest['baseline']['archive']; cand=ROOT/manifest['latestReviewed']['archive']
        with tempfile.TemporaryDirectory() as tmp:
            dest=Path(tmp); out=dest/'out.json'
            cmd=[sys.executable,str(ROOT/'Tools/upstream_provenance.py'),'--json',str(out)]
            subprocess.run(cmd,check=True,capture_output=True)
            data=json.loads(out.read_text())
            before,after=archive_files(base),archive_files(cand)
            self.assertEqual(set(r['path'] for r in data['changes']),set(delta(before,after)))
            self.assertEqual(data['summary']['originFileRecords'],len(before)+len(after))
            self.assertEqual(data['summary']['deferredWithoutDestination'],21)
            self.assertEqual(data['summary']['pendingDecisions'],0)
            no_destination=[r for r in data['changes'] if r['mapping']['status']=='unmapped']
            self.assertEqual(len(no_destination),21)
            self.assertTrue(all(r['disposition']=='deferred' for r in no_destination))
            self.assertEqual(data['summary']['ambiguousSwiftDeclarations'],0)
            # F04 adds 4 exact initializer anchors and one split keep-alive
            # ownership anchor per pinned historical origin (10 total), then
            # maps both historical PiP ensureController declarations.
            # Fix1 resolves both historical NativeMicrophone initializer anchors.
            self.assertEqual(data["summary"]["reviewedSwiftLinks"],589)
            self.assertEqual(data['summary']['staleSwiftLinks'],0)
            moved=next(r for r in data['provenance'] if r['originPath']=='App/MediaSockets.swift')
            self.assertTrue(any(d['path'].startswith('Modules/DerPlayCarWithinTransport/') for d in moved['destinations']))
            self.assertTrue(any(s['name']=='MediaTCPListener' and s['candidates'] for s in moved['symbols']))
            # Synthetic next snapshot changes a real relocated upstream path.
            # It is not a real new upstream commit, nor a provider upgrade.
            candidate=dest/'fixture.zip'
            with zipfile.ZipFile(candidate,'w',compression=zipfile.ZIP_DEFLATED) as z:
                for rel,content in after.items():
                    if rel=='App/MediaSockets.swift':content+=b'\n// synthetic upstream change\n'
                    z.writestr(rel,content)
            with zipfile.ZipFile(candidate,'a') as z:
                z.writestr('App/UnmappedCandidateFixture.swift',b'struct NewCandidateFixture {}')
            report=dest/'review.md'
            result=subprocess.run(cmd+['--candidate-zip',str(candidate),'--candidate-commit','0'*40,'--require-reviewed','--report',str(report)],capture_output=True)
            self.assertEqual(result.returncode,2,result.stderr.decode())
            data=json.loads(out.read_text());self.assertEqual(len(data['changes']),2)
            self.assertIn('00000000:App/UnmappedCandidateFixture.swift',report.read_text())
            changed=next(r for r in data['changes'] if r['path']=='App/MediaSockets.swift');self.assertEqual(changed['path'],'App/MediaSockets.swift')
            self.assertEqual(changed['disposition'],'pending');self.assertTrue(changed['mapping']['destinations'])
            # The full candidate, including paths that did not change from the
            # last reviewed snapshot, must have origin records under its own commit.
            self.assertEqual({r['originPath'] for r in data['candidateProvenance']}, set(after) | {'App/UnmappedCandidateFixture.swift'})
            self.assertTrue(all(r['originCommit']=='0'*40 for r in data['candidateProvenance']))
            # A different file tree cannot reuse either known pinned commit.
            for pin in ('baseline','latestReviewed'):
                bad=subprocess.run(cmd+['--candidate-zip',str(candidate),'--candidate-commit',manifest[pin]['commit']],capture_output=True)
                self.assertNotEqual(bad.returncode,0)
                self.assertIn(b'candidate content contradicts pinned commit',bad.stderr)
            # Repacked identical content is permitted (archive hash remains distinct).
            repacked=dest/'repacked.zip'
            with zipfile.ZipFile(repacked,'w',compression=zipfile.ZIP_STORED) as z:
                for rel,content in after.items():
                    z.writestr(rel,content)
            same=subprocess.run(cmd+['--candidate-zip',str(repacked),'--candidate-commit',manifest['latestReviewed']['commit'],'--require-reviewed'],capture_output=True)
            self.assertEqual(same.returncode,0,same.stderr.decode())
            same_data=json.loads(out.read_text())
            self.assertEqual(same_data['summary']['candidateChanges'],0)
            self.assertNotEqual(same_data['candidateSHA256'],manifest['latestReviewed']['sha256'])
            self.assertEqual(same_data['summary']['candidateOriginFileRecords'],len(after))
            self.assertEqual(same_data['summary']['priorPendingDecisions'],data['summary']['priorPendingDecisions'])

if __name__=='__main__':unittest.main(verbosity=2)
