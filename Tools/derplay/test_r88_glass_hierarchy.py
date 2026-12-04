import unittest
from test_glass_ui import GLASS

class GlassHierarchyTests(unittest.TestCase):
    # Dashboard modifiers intentionally apply to expandedRows, which wraps rows
    # in a flexible width frame for the UIKit-hosted home column.
    def test_dashboard_native_glass_has_no_extra_shadow(self):
        body = GLASS.split('@ViewBuilder var body: some View {', 1)[1].split('private var fallback:', 1)[0]
        native = body.split('if #available(iOS 26.0, macCatalyst 26.0, *) {', 1)[1].split('} else {', 1)[0]
        self.assertIn('expandedRows.glassEffect(.regular, in: .rect(cornerRadius: 23))', native)
        self.assertNotIn('.shadow(', native)
    def test_dashboard_keeps_accessible_solid_and_legacy_material(self):
        self.assertIn('rows.fixedSize(horizontal: false, vertical: true)', GLASS)
        self.assertIn('.frame(width: state.layoutWidth, alignment: .topLeading)', GLASS)
        self.assertIn('expandedRows.background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 23))', GLASS)
        self.assertIn('expandedRows.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 23))', GLASS)
