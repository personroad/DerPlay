import unittest, json
import candidate_lock as guard

class ConnectionLayoutTests(unittest.TestCase):
    def test_root_layout(self):
        s=(guard.ROOT/'App/SettingsUI.swift').read_text()
        root=s.split('if firstCardTopSpacing != nil {',1)[1].split('NSLayoutConstraint.activate',1)[0]
        self.assertIn('estimatedSectionHeaderHeight = 0',root)
        self.assertIn('estimatedSectionFooterHeight = 0',root)
        reload=s.split('func reload() {',1)[1].split('private func containsEditingField',1)[0]
        for token in ('sameStructure','anchorDistance','UIView.performWithoutAnimation','layoutIfNeeded()','adjustedContentInset','setContentOffset','containsEditingField'):
            self.assertIn(token,reload)
    def test_lock_scope(self):
        p=guard.ROOT/'DerPlay/R236-candidate-lock.json'; old=json.loads(p.read_text()); new=json.loads((guard.ROOT/'DerPlay/R237-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(p.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual(old['methods'],new['methods'])
        self.assertEqual({n for n in old['files'] if old['files'][n]!=new['files'][n]}, {'App/SettingsUI.swift'})
