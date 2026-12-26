#!/usr/bin/env python3
"""Read-only CarWithin provenance and complete, hash-bound candidate review.

File routes are explicit, with same-path fallback. Lexical Swift anchors are
supplemented by hash-bound, manually reviewed split-method links. Neither is
proof of equivalent behavior. No source or pin is edited.
"""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import stat
import zipfile

ROOT = Path(__file__).resolve().parents[1]
DECL = re.compile(r'^\s*(?:@MainActor\s+)?(?:(?:public|private|fileprivate|internal|open|final|static|class|mutating|nonmutating|override|nonisolated|convenience|required|indirect|distributed|lazy|weak|unowned)\s+)*(?P<kind>class|struct|enum|protocol|actor|extension|func|typealias|init|deinit)\b\s*(?P<name>[\w]+)?')
DECISIONS = {'direct-sync', 'adapted', 'equivalent', 'deferred'}


def digest(data):
    return hashlib.sha256(data).hexdigest() if data is not None else None


def safe_rel(path):
    p = PurePosixPath(path)
    if not path or path == '.' or '\\' in path or p.is_absolute() or '..' in p.parts or p.as_posix() != path:
        raise ValueError(f'unsafe path: {path!r}')
    return path


def archive_files(path):
    result = {}
    directories = set()
    with zipfile.ZipFile(path) as z:
        for item in z.infolist():
            directory = item.is_dir()
            name = safe_rel(item.filename[:-1] if directory else item.filename)
            # The audit models ordinary file bytes, not links or special files.
            # Reject rather than silently interpreting a link target as source.
            mode = stat.S_IFMT(item.external_attr >> 16) if item.create_system == 3 else 0
            if mode not in (0, stat.S_IFDIR if directory else stat.S_IFREG):
                raise ValueError(f'unsupported archive entry type: {name}')
            if directory:
                directories.add(name)
                continue
            if name in result:
                raise ValueError(f'duplicate archive path: {name}')
            result[name] = z.read(item)
    if not result:
        raise ValueError('empty source archive')
    # Check the full tree before removing a GitHub wrapper: explicit empty
    # directories may conflict with a file even if no child file is present.
    for name in result.keys() | directories:
        if (name in result and name in directories) or any(
                parent.as_posix() in result for parent in PurePosixPath(name).parents if parent.as_posix() != '.'):
            raise ValueError(f'file/directory collision: {name}')
    # The supplied snapshots are root-relative; also support GitHub wrapper dirs.
    roots = {n.split('/')[0] for n in result}
    if len(roots) == 1 and next(iter(roots)).lower().startswith('carwithin-') and all('/' in n for n in result):
        result = {n.split('/', 1)[1]: data for n, data in result.items()}
    return result


def declarations(data):
    result = []
    for line, text in enumerate(data.decode('utf-8', errors='replace').splitlines(), 1):
        match = DECL.match(text)
        if match:
            kind, name = match.group('kind', 'name')
            if kind in ('init', 'deinit'):
                name = kind
            if name:
                result.append({'kind': kind, 'name': name, 'line': line, 'declaration': text.strip()})
    return result


def resolve(root, rel):
    path = (root / safe_rel(rel)).resolve()
    if not path.is_relative_to(root.resolve()):
        raise ValueError(f'path escapes active source: {rel}')
    return path


def routes_for(root, rel, routes, commit):
    route = routes.get(rel, {})
    mapped = list(route.get('destinations', [])) + list(route.get('originDestinations', {}).get(commit, []))
    if resolve(root, rel).is_file():
        mapped.insert(0, rel)
    return list(dict.fromkeys(mapped)), route


def source_record(root, rel, data, routes, commit):
    targets, route = routes_for(root, rel, routes, commit)
    destinations = []
    # Keep the original target/declaration order while avoiding a full scan of
    # every destination declaration for each origin symbol. The provenance
    # audit processes whole upstream snapshots, so this lookup must stay close
    # to linear in the number of declarations rather than quadratic.
    index_by_symbol = {}
    index_by_path_declaration = {}
    for target in targets:
        f = resolve(root, target)
        if not f.is_file():
            raise ValueError(f'stale source-map route {rel} -> {target}')
        content = f.read_bytes()
        destinations.append({'path': target, 'sha256': digest(content)})
        if target.endswith('.swift'):
            for declaration in declarations(content):
                indexed = dict(declaration, path=target)
                index_by_symbol.setdefault((declaration['kind'], declaration['name']), []).append(indexed)
                index_by_path_declaration.setdefault((target, declaration['declaration']), []).append(indexed)
    symbols = []
    origin_hash = digest(data)
    reviewed_by_origin = {}
    for link in route.get('reviewedSymbols', []):
        key = (link['originCommit'], link['originSHA256'], link['originLine'], link['originDeclaration'])
        reviewed_by_origin.setdefault(key, []).append(link)
    retired_by_origin = {}
    for link in route.get('retiredSymbols', []):
        key = (link['originCommit'], link['originSHA256'], link['originLine'], link['originDeclaration'])
        retired_by_origin.setdefault(key, []).append(link)
    destination_hashes = {d['path']: d['sha256'] for d in destinations}
    if rel.endswith('.swift') and data is not None and not (len(destinations)==1 and destinations[0]['sha256']==origin_hash):
        for declaration in declarations(data):
            name = route.get('symbolAliases', {}).get(declaration['name'], declaration['name'])
            matches = list(index_by_symbol.get((declaration['kind'], name), ()))
            # Prefer an exact declaration signature when same-named overloads
            # or lifecycle methods exist in several destination types. If no
            # exact declaration survives (for example, a renamed or adapted
            # signature), retain the broader lexical candidates for review;
            # never infer equivalence from a partial signature.
            exact = [d for d in matches if d['declaration'] == declaration['declaration']]
            if exact:
                matches = exact
            # Explicit reviewed links may point from one original method to
            # multiple current methods (including renamed methods). Bind them
            # to the immutable origin and each exact destination file revision.
            origin_key = (commit, origin_hash, declaration['line'], declaration['declaration'])
            reviewed = reviewed_by_origin.get(origin_key, [])
            retired = retired_by_origin.get(origin_key, [])
            if len(reviewed) + len(retired) > 1:
                raise ValueError(f'duplicate reviewed symbol: {rel}:{declaration["line"]}')
            if retired:
                link = retired[0]
                hashes = destination_hashes
                # A deliberately removed private helper has no implementation
                # target. Bind the review to its actual former file and require
                # no remaining lexical candidates. Any edit requires re-review.
                valid = (not matches and rel in hashes and
                         link.get('reviewedFileSHA256') == hashes[rel] and bool(link['reason'].strip()))
                symbols.append(dict(declaration, candidates=matches,
                                    status='reviewed-retired' if valid else 'review-stale', reviewReason=link['reason']))
            elif reviewed:
                link = reviewed[0]
                hashes = destination_hashes
                explicit = []
                for target in link['targets']:
                    if target['path'] not in targets:
                        raise ValueError(f'reviewed symbol target outside file route: {rel} -> {target["path"]}')
                    found = list(index_by_path_declaration.get((target['path'], target['declaration']), ()))
                    # A reviewed, hash-bound line is required to distinguish
                    # identical declaration text in different types in one file.
                    # Legacy links without a line still require a unique match.
                    if 'line' in target:
                        line = target['line']
                        found = [d for d in found if type(line) is int and line > 0 and d['line'] == line]
                    if hashes.get(target['path']) == target['sha256'] and len(found) == 1:
                        explicit.extend(found)
                valid = bool(link['targets']) and len(explicit) == len(link['targets']) and bool(link['reason'].strip())
                symbols.append(dict(declaration, candidates=explicit if valid else matches,
                                    status='reviewed-link' if valid else 'review-stale', reviewReason=link['reason']))
            else:
                symbols.append(dict(declaration, candidates=matches,
                                    status='unmapped' if not matches else 'candidate' if len(matches)==1 else 'ambiguous'))
    status = ('unmapped' if not destinations else 'identical' if len(destinations)==1 and destinations[0]['sha256']==origin_hash
              else 'explicit-review-route' if route else 'same-path-review')
    return {'originCommit':commit, 'originPath':rel, 'originSHA256':origin_hash, 'status':status,
            'reason':route.get('reason','Same-path lookup only; no semantic equivalence inferred.'),
            'destinations':destinations, 'symbols':symbols}


def delta(base, candidate):
    return {p: {'beforeSHA256':digest(base.get(p)), 'afterSHA256':digest(candidate.get(p)),
                'change':'added' if p not in base else 'deleted' if p not in candidate else 'modified'}
            for p in sorted(base.keys() | candidate.keys()) if base.get(p)!=candidate.get(p)}


def external_evidence_allowed(rel):
    """External evidence is documentation only, never executable project files."""
    return Path(rel).suffix.lower() == ".md"


def evidence_matches(root, entry, evidence_root=None):
    if not isinstance(entry, dict) or not isinstance(entry.get('path'), str):
        return False
    path = resolve(root, entry['path'])
    # Only missing public evidence may be supplied externally. A changed public
    # file must still fail, and the external directory cannot supply source code.
    if not path.exists() and evidence_root is not None:
        if not external_evidence_allowed(entry['path']):
            return False
        path = resolve(evidence_root, entry['path'])
    return path.is_file() and entry.get('sha256') == digest(path.read_bytes())


def destination_hash_differences(expected, actual):
    """Report changed, missing and newly routed files without approving them."""
    if not isinstance(expected, dict):
        return None
    return {path: {'expected': expected.get(path), 'actual': actual.get(path)}
            for path in sorted(expected.keys() | actual.keys())
            if expected.get(path) != actual.get(path)}


def review(root, base, candidate, routes, base_commit, candidate_commit, ledger, evidence_root=None):
    rows = []
    for rel, change in delta(base,candidate).items():
        # Resolve from both sides. Deleted files cannot be silently forgotten;
        # moved/split files still need review even if the old path no longer exists.
        record = source_record(root, rel, candidate.get(rel,base.get(rel)), routes,
                               candidate_commit if rel in candidate else base_commit)
        entry = ledger.get(rel, {})
        destination_hashes = {d['path']:d['sha256'] for d in record['destinations']}
        # A commit-specific route may disappear in the candidate while the
        # previously migrated implementation remains active. Keep that review
        # scope separate from exact candidate-byte direct-sync verification.
        previous = source_record(root, rel, base[rel], routes, base_commit) if rel in base and rel in candidate else None
        previous_only = {d['path']:d['sha256'] for d in previous['destinations']
                         if d['path'] not in destination_hashes} if previous else {}
        decision = entry.get('decision')
        evidence = entry.get('evidence')
        evidence_failures = ([e.get('path') if isinstance(e, dict) else None
                              for e in evidence if not evidence_matches(root, e, evidence_root)]
                             if isinstance(evidence, list) and evidence else [None])
        valid_evidence = not evidence_failures
        direct = (change['afterSHA256'] is None and not destination_hashes or
                  change['afterSHA256'] is not None and len(destination_hashes)==1 and
                  next(iter(destination_hashes.values()))==change['afterSHA256'])
        valid = (entry.get('beforeSHA256') == change['beforeSHA256'] and
                 entry.get('afterSHA256') == change['afterSHA256'] and
                 decision in DECISIONS and
                 isinstance(entry.get('reason'),str) and bool(entry['reason'].strip()) and
                 valid_evidence and entry.get('destinationHashes') == destination_hashes and
                 entry.get('previousOnlyDestinationHashes', {}) == previous_only and
                 (decision!='direct-sync' or direct) and
                 (decision not in {'adapted','equivalent'} or bool(destination_hashes)))
        rows.append(dict(change, path=rel, mapping=record, previousMapping=previous,
                         previousOnlyDestinationHashes=previous_only,
                         disposition=entry['decision'] if valid else 'pending',
                         review=entry if valid else None,
                         reviewDiagnostics={
                             'evidenceFailures': evidence_failures,
                             'destinationHashMismatch': entry.get('destinationHashes') != destination_hashes,
                             'destinationHashDifferences': destination_hash_differences(entry.get('destinationHashes'), destination_hashes),
                             'previousDestinationHashDifferences': destination_hash_differences(entry.get('previousOnlyDestinationHashes', {}), previous_only),
                             'previousDestinationHashMismatch': entry.get('previousOnlyDestinationHashes', {}) != previous_only,
                             'originHashMismatch': any(entry.get(k) != change[k] for k in ('beforeSHA256', 'afterSHA256')),
                         } if not valid else None))
    return rows


def unresolved_declarations(summary):
    # Keep declaration coverage separate from file disposition and functional acceptance.
    return sum(summary[k] for k in (
        'ambiguousSwiftDeclarations', 'unmappedSwiftDeclarations', 'staleSwiftLinks',
        'candidateAmbiguousSwiftDeclarations', 'candidateUnmappedSwiftDeclarations', 'candidateStaleSwiftLinks'))

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--active-root', type=Path, default=ROOT)
    ap.add_argument('--candidate-zip', type=Path, help='Explicit new candidate; defaults to historical reviewed snapshot')
    ap.add_argument('--candidate-commit', help='Declared full upstream commit of supplied candidate')
    ap.add_argument('--json', type=Path, required=True)
    ap.add_argument('--report', type=Path)
    ap.add_argument('--require-reviewed', action='store_true', help='Fail if any candidate delta lacks a current disposition. Not full release acceptance.')
    ap.add_argument('--require-resolved-declarations', action='store_true', help='Fail for ambiguous, unmapped or stale Swift declaration anchors in both historical and explicit candidate reports. Unique lexical candidates are not semantic equivalence.')
    ap.add_argument('--evidence-root', type=Path, help='Separate authorized directory for missing review evidence; original hashes remain mandatory.')
    args=ap.parse_args()
    if args.evidence_root is not None and not args.evidence_root.is_dir():
        ap.error('--evidence-root must be an existing directory')
    root=args.active_root.resolve()
    manifest=json.loads((root/'Upstream/manifest.json').read_text())
    mapping=json.loads((root/'Upstream/SourceMap.json').read_text())
    ledger=json.loads((root/'Upstream/IntegrationLedger.json').read_text())
    if mapping['schemaVersion']!=1 or ledger['schemaVersion']!=1:
        raise ValueError('unsupported source-map/ledger schema')
    origins={}
    for key in ('baseline','latestReviewed'):
        pin=manifest[key]; archive=resolve(root,pin['archive'])
        if digest(archive.read_bytes())!=pin['sha256']:
            raise ValueError(f'pinned archive hash mismatch: {archive}')
        origins[key]=archive_files(archive)
    routes=mapping['routes']
    if args.candidate_zip:
        if not args.candidate_commit or not re.fullmatch('[0-9a-fA-F]{40}',args.candidate_commit):
            ap.error('new candidate requires --candidate-commit (40 hex characters)')
        base_key='latestReviewed'; candidate=archive_files(args.candidate_zip)
        candidate_commit=args.candidate_commit.lower(); candidate_hash=digest(args.candidate_zip.read_bytes())
        # Commit IDs identify immutable file trees. A re-packed archive may
        # have different ZIP metadata, but it cannot contradict a known pin.
        for key, files in origins.items():
            if candidate_commit == manifest[key]['commit'] and candidate != files:
                raise ValueError(f'candidate content contradicts pinned commit: {candidate_commit}')
        for pin in manifest.get('reviewCandidates', []):
            if pin['commit'] == candidate_commit:
                canonical = resolve(root, pin['archive'])
                if digest(canonical.read_bytes()) != pin['sha256'] or candidate != archive_files(canonical):
                    raise ValueError(f'candidate content contradicts canonical review snapshot: {candidate_commit}')
    else:
        if args.candidate_commit:
            ap.error('--candidate-commit requires --candidate-zip')
        base_key='baseline'; candidate=origins['latestReviewed']
        candidate_commit=manifest['latestReviewed']['commit']; candidate_hash=manifest['latestReviewed']['sha256']
    # Validate explicit routes even for unchanged files, and permit routes to
    # newly introduced candidate paths during review of that candidate.
    known_route_origins = [*origins.values(), candidate]
    known_route_commits = {manifest['baseline']['commit'], manifest['latestReviewed']['commit'], candidate_commit}
    for pin in manifest.get('reviewCandidates', []):
        archive = resolve(root, pin['archive'])
        if digest(archive.read_bytes()) != pin['sha256']:
            raise ValueError(f'pinned candidate archive hash mismatch: {archive}')
        known_route_origins.append(archive_files(archive))
        known_route_commits.add(pin['commit'])
    for rel in routes:
        if not any(rel in o for o in known_route_origins):
            raise ValueError(f'unknown origin route: {rel}')
        origin_routes = routes[rel].get('originDestinations', {})
        if any(commit not in known_route_commits for commit in origin_routes):
            raise ValueError(f'unknown origin-specific commit: {rel}')
        for dest in routes[rel].get('destinations', []) + [d for paths in origin_routes.values() for d in paths]:
            if not resolve(root,dest).is_file():
                raise ValueError(f'stale source-map route: {rel} -> {dest}')
    provenance=[]
    for key, files in origins.items():
        commit=manifest[key]['commit']
        for rel,data in sorted(files.items()):
            # All original files are represented. Identical file hashes do not
            # assert integration correctness; changed Swift files get anchors.
            provenance.append(source_record(root,rel,data,routes,commit))
    # Keep historical counts stable and expose the complete explicit candidate
    # separately. A delta alone omits unchanged files and their new origin IDs.
    candidate_provenance = ([source_record(root, rel, data, routes, candidate_commit)
                             for rel, data in sorted(candidate.items())] if args.candidate_zip else [])
    base_pin=manifest[base_key]
    # A decision must belong to the exact snapshot pair, never another update.
    ledger_key=f"{base_pin['sha256']}:{candidate_hash}"
    batch=ledger.get('batches',{}).get(ledger_key,{})
    if batch and (batch.get('baseCommit')!=base_pin['commit'] or batch.get('candidateCommit')!=candidate_commit):
        raise ValueError('ledger snapshot commit identity mismatch')
    rows=review(root,origins[base_key],candidate,routes,base_pin['commit'],candidate_commit,batch.get('paths',{}), args.evidence_root)
    pending=sum(r['disposition']=='pending' for r in rows)
    historical_rows=[]
    if args.candidate_zip:
        old, reviewed=manifest['baseline'],manifest['latestReviewed']
        historical_key=f"{old['sha256']}:{reviewed['sha256']}"
        historical=ledger.get('batches',{}).get(historical_key,{})
        if historical and (historical.get('baseCommit')!=old['commit'] or historical.get('candidateCommit')!=reviewed['commit']):
            raise ValueError('historical ledger snapshot commit identity mismatch')
        historical_rows=review(root,origins['baseline'],origins['latestReviewed'],routes,
                               old['commit'],reviewed['commit'],historical.get('paths',{}), args.evidence_root)
    historical_pending=sum(r['disposition']=='pending' for r in historical_rows)
    missing=sum(r['status']=='unmapped' for r in provenance)
    deferred_without_destination=sum(r['mapping']['status']=='unmapped' and r['disposition']=='deferred' for r in rows)
    payload={'baselineCommit':base_pin['commit'],'baselineSHA256':base_pin['sha256'],
             'candidateCommit':candidate_commit,'candidateSHA256':candidate_hash,'ledgerKey':ledger_key,
             'historicalRehearsal':not bool(args.candidate_zip),'provenance':provenance,
             'candidateProvenance':candidate_provenance,'changes':rows,
             'historicalBacklog':historical_rows,
             'summary':{'originFileRecords':len(provenance),'explicitRoutes':len(routes),
                        'candidateOriginFileRecords':len(candidate_provenance),
                        'candidateUnmappedOriginRecords':sum(r['status']=='unmapped' for r in candidate_provenance),
                        'candidateAmbiguousSwiftDeclarations':sum(d['status']=='ambiguous' for r in candidate_provenance for d in r['symbols']),
                        'candidateUnmappedSwiftDeclarations':sum(d['status']=='unmapped' for r in candidate_provenance for d in r['symbols']),
                        'candidateStaleSwiftLinks':sum(d['status']=='review-stale' for r in candidate_provenance for d in r['symbols']),
                        'unmappedOriginRecords':missing,'deferredWithoutDestination':deferred_without_destination,
                        'candidateChanges':len(rows),'pendingDecisions':pending,
                        'priorPendingDecisions':historical_pending,
                        'unmappedSwiftDeclarations':sum(d['status']=='unmapped' for r in provenance for d in r['symbols']),
                        'ambiguousSwiftDeclarations':sum(d['status']=='ambiguous' for r in provenance for d in r['symbols']),
                        'reviewedSwiftLinks':sum(d['status']=='reviewed-link' for r in provenance for d in r['symbols']),
                        'reviewedRetiredSwiftDeclarations':sum(d['status']=='reviewed-retired' for r in provenance for d in r['symbols']),
                        'staleSwiftLinks':sum(d['status']=='review-stale' for r in provenance for d in r['symbols'])}}
    args.json.parent.mkdir(parents=True,exist_ok=True)
    args.json.write_text(json.dumps(payload,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    lines=['# CarWithin provenance and candidate disposition audit','',f"Base: `{base_pin['commit']}`",f'Candidate: `{candidate_commit}`','',
           'Read-only audit. Reviewed links and lexical candidates are not semantic equivalence or a build/upgrade claim.','',
           *[f'- {k}: {v}' for k,v in payload['summary'].items()],'',
           '| Upstream changed path | Change | Active review locations | Decision |','|---|---|---|---|']
    for r in rows:
        dest=', '.join('`'+d['path']+'`' for d in r['mapping']['destinations'])
        if r['previousOnlyDestinationHashes']:
            dest += ('; ' if dest else '') + 'previous-only: ' + ', '.join('`'+p+'`' for p in r['previousOnlyDestinationHashes'])
        if not dest:
            dest='**Explicitly deferred; no active destination**' if r['disposition']=='deferred' else '**No mapping — review required**'
        lines.append(f"| `{r['path']}` | {r['change']} | {dest} | {r['disposition']} |")
    if historical_rows:
        lines+=['','## Outstanding historical paths (not erased by a new candidate)','']
        lines += [f"- `{r['path']}`" for r in historical_rows if r['disposition']=='pending']
    lines+=['','## Origins without an active implementation destination','',
            'No destination is intentionally different from an unresolved decision. The following candidate paths have an explicit ledger disposition; they are not claimed as iOS implementations.','']
    disposition_by_path={r['path']:r for r in rows}
    seen_origins=set()
    for origin in (r for r in provenance + candidate_provenance if r['status']=='unmapped'):
        origin_key=(origin['originCommit'],origin['originPath'])
        if origin_key in seen_origins:
            continue
        seen_origins.add(origin_key)
        decision=disposition_by_path.get(origin['originPath']) if origin['originCommit']==candidate_commit else None
        if decision and decision['disposition']=='deferred':
            reason=decision['review']['reason']
            lines.append(f"- `{origin['originCommit'][:8]}:{origin['originPath']}` — deferred: {reason}")
        else:
            lines.append(f"- `{origin['originCommit'][:8]}:{origin['originPath']}` — no active destination / disposition not attached to this origin revision")
    if args.report:
        args.report.parent.mkdir(parents=True,exist_ok=True); args.report.write_text('\n'.join(lines)+'\n',encoding='utf-8')
    print(json.dumps(payload['summary'],ensure_ascii=False))
    if args.require_reviewed and (pending or historical_pending):
        return 2
    if args.require_resolved_declarations and unresolved_declarations(payload['summary']):
        return 3
    return 0


if __name__=='__main__':
    raise SystemExit(main())
