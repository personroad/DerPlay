import os
import unittest
from review_history import classify, sha

@unittest.skipUnless(os.environ.get('DERPLAY_SWIFT_REVIEW_INDEX'), 'compiled SwiftSyntax helper required')
class MethodTests(unittest.TestCase):
    def test_cases(self):
        old = b'class A {\n func f() {\n  print("}")\n }\n func g() {}\n}\n'
        target = dict(path='A.swift', sha256=sha(old), declaration='func f() {', line=2)
        parser = os.environ['DERPLAY_SWIFT_REVIEW_INDEX']
        for new, expected in [
            (old.replace(b'func g() {}', b'func g() { print(2) }'), 'exact-method-scope-migration-candidate'),
            (old.replace(b'print("}")', b'print("{")'), 'business-review-required'),
            (old.replace(b'class A', b'class B'), 'business-review-required'),
            (old.replace(b'class A', b'class A: NSObject'), 'business-review-required'),
            (old.replace(b'func g() {}', b'func f() { }\n func g() {}').replace(b'func f() { }', b'func f() {\n }'), 'ambiguous-review-required'),
            (old[:-2], 'business-review-required'),
        ]:
            with self.subTest(new=new):
                self.assertEqual(classify(old,new,target,parser)[0],expected)

if __name__ == '__main__': unittest.main()
