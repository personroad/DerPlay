"""Method extraction for current-source behavioral assertions."""
import re

def method(source: str, name: str) -> str:
    match = re.search(r'(?m)^\s*(?:(?:override|@discardableResult|private)\s+)*func\s+' + re.escape(name) + r'\s*\(', source)
    if not match:
        raise AssertionError(f'missing method {name}')
    start = source.find('{', match.end())
    depth = 0
    for i in range(start, len(source)):
        if source[i] == '{': depth += 1
        elif source[i] == '}':
            depth -= 1
            if depth == 0: return source[start:i+1]
    raise AssertionError(f'unclosed method {name}')

