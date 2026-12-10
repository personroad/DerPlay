#!/usr/bin/env python3
"""Review candidate settings changes without altering source or merging.
Usage: python3 Tools/audit_settings_delta.py OLD_UPSTREAM_ROOT NEW_UPSTREAM_ROOT [--current DERPLAY_ROOT]
Static row inventory, including duplicates and changed conditional/handler bodies.
Computed, SwiftUI and localized dynamic items still require manual review.
"""
import argparse, collections, hashlib, json, pathlib, re
# Track UIKit settings row calls in app Swift sources; compare source context by containing declaration.
ROW = re.compile(r'\.(page|control|action|externalLink|field|info|guide)\s*\(\s*(?:CWL\(\s*)?"([^"\n]+)"')
FUNC = re.compile(r'(?m)^\s*(?:(?:private|fileprivate|internal|public|static|final|override|@objc|@MainActor)\s+)*func\s+(\w+)\s*\(')
def inventory(root):
    result = collections.Counter(); contexts = {}
    for path in sorted((root / 'App').rglob('*.swift')):
        text = path.read_text(encoding='utf-8'); funcs = list(FUNC.finditer(text)); idx = -1
        for match in ROW.finditer(text):
            while idx + 1 < len(funcs) and funcs[idx + 1].start() < match.start(): idx += 1
            name = funcs[idx].group(1) if idx >= 0 else '<file>'
            key = (str(path.relative_to(root)), name, match.group(1), match.group(2))
            result[key] += 1
            if idx >= 0:
                body = text[funcs[idx].start():funcs[idx+1].start() if idx+1<len(funcs) else len(text)]
                contexts[key] = hashlib.sha256(body.encode()).hexdigest()
    return result, contexts
def entries(counter):
    return [dict(file=k[0], function=k[1], type=k[2], title=k[3], count=n) for k,n in sorted(counter.items())]
def main():
    p=argparse.ArgumentParser(description=__doc__); p.add_argument('old',type=pathlib.Path); p.add_argument('new',type=pathlib.Path); p.add_argument('--current',type=pathlib.Path); args=p.parse_args()
    for root in [args.old,args.new]+([args.current] if args.current else []):
        if not (root/'App').is_dir(): p.error(f'No App directory in {root}')
    old, oldctx=inventory(args.old); new,newctx=inventory(args.new)
    changed=collections.Counter({k: min(old[k],new[k]) for k in old.keys()&new.keys() if oldctx.get(k)!=newctx.get(k)})
    report={'added':entries(new-old),'removed':entries(old-new),'changed_containing_function':entries(changed),'limitations':'Literal UIKit row inventory only; changed containing function is a review signal, not proof of a menu change. Dynamic rows, SwiftUI, mode conditions and semantic equivalents need manual audit.'}
    if args.current:
        cur,_=inventory(args.current); titles={k[3] for k in cur}; missing=collections.Counter({k:n for k,n in new.items() if k[3] not in titles}); report['upstream_titles_not_found_literally_in_derplay']=entries(missing)
    print(json.dumps(report,ensure_ascii=False,indent=2))
if __name__=='__main__': main()
