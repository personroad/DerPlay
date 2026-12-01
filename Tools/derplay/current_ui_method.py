"""Shared UI method extraction, independent of historical locks."""
import re
def method(text,name):
 m=re.search(r'^    (?:@objc )?(?:(?:private|fileprivate|override) )?func '+re.escape(name)+r'\(',text,re.M); assert m,name
 end=re.search(r'^    (?:(?:@objc )?(?:(?:private|fileprivate|override) )?(?:func|var|let|static|struct|enum)\b|// MARK:)|^}',text[m.end():],re.M)
 return text[m.start():m.end()+(end.start() if end else len(text)-m.end())].rstrip()
