"""R423 home-column width and preview geometry regression guards.

These are source-level checks; they do not replace Auto Layout or iPhone UI tests.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
CONTROLLER = (ROOT / "App/ReceiverViewController.swift").read_text()
GLASS = (ROOT / "App/DerPlayGlassUI.swift").read_text()
from test_glass_ui import method


class R425HomeLayoutTests(unittest.TestCase):
    def test_dashboard_glass_uses_expanded_rows_before_material(self):
        self.assertIn(
            "rows.fixedSize(horizontal: false, vertical: true)", GLASS
        )
        self.assertIn(
            "expandedRows.glassEffect(.regular, in: .rect(cornerRadius: 23))", GLASS
        )
        self.assertIn(
            "expandedRows.background(.ultraThinMaterial", GLASS
        )
        self.assertIn(
            ".frame(width: state.layoutWidth, alignment: .topLeading)",
            GLASS[GLASS.index("@ViewBuilder var body: some View", GLASS.index("struct DerPlayGlassDashboard")):GLASS.index("private var fallback", GLASS.index("struct DerPlayGlassDashboard"))],
        )

    def test_host_and_column_are_not_intrinsic_width_limited(self):
        self.assertIn("stack.axis = .vertical; stack.alignment = .fill; stack.distribution = .fill", CONTROLLER)
        self.assertIn("dashboardHost.view.setContentHuggingPriority(.defaultLow, for: .horizontal)", CONTROLLER)
        self.assertIn("dashboardHost.view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)", CONTROLLER)
        self.assertIn("dashboardHost.view.widthAnchor.constraint(equalTo: stack.widthAnchor)", CONTROLLER)

    def test_home_column_expands_to_viewport_but_keeps_tablet_cap(self):
        self.assertIn("private var homeDashboardWidthConstraint: NSLayoutConstraint?", CONTROLLER)
        self.assertIn("let homeColumnWidth = stack.widthAnchor.constraint(equalToConstant: 0)", CONTROLLER)
        self.assertIn("homeDashboardWidthConstraint = homeColumnWidth", CONTROLLER)
        self.assertIn("let targetWidth = min(max(0, viewportWidth - 32), 720)", CONTROLLER)
        self.assertIn("widthConstraint.constant = targetWidth", CONTROLLER)
        self.assertIn("updateHomeDashboardColumnWidth()", CONTROLLER)
        self.assertNotIn("minimumColumnWidth.priority = UILayoutPriority(999)", CONTROLLER)
        self.assertNotIn("stack.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor", CONTROLLER)
        self.assertIn("stack.centerXAnchor.constraint(equalTo: scroll.contentLayoutGuide.centerXAnchor)", CONTROLLER)

    def test_preview_keeps_negotiated_raster_aspect(self):
        self.assertIn("multiplier: displayAspectHeight", CONTROLLER)
        self.assertNotIn("previewHeight", CONTROLLER)
        self.assertIn("videoHeight.priority = UILayoutPriority(999)", CONTROLLER)
        self.assertNotIn("placeholderHeight", CONTROLLER)
        self.assertIn("let aspect = presentation.rowAspect", CONTROLLER)

    def test_placeholder_card_uses_the_selected_display_raster_ratio(self):
        self.assertIn("let plan = running ? (liveDisplay ?? planDisplay(for: targetScreen)) : planDisplay(for: targetScreen)", CONTROLLER)
        self.assertIn("let presentation = homePreviewPresentation(width: target.width, height: target.height)", CONTROLLER)
        self.assertIn("derPlayPreviewPlaceholder.leadingAnchor.constraint(equalTo: inlineVideoShadow.leadingAnchor)", CONTROLLER)
        self.assertIn("target = inlineVideoShadow.convert(inlineVideoShadow.bounds, to: persistentVideoHost)", method(CONTROLLER,'layoutPersistentVideoCard'))

    def test_footer_button_remains_tied_to_home_column(self):
        self.assertIn("footer.bottomAnchor.constraint(equalTo: homeViewportGuide.bottomAnchor)", CONTROLLER)
        self.assertIn("homeViewportGuide.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)", CONTROLLER)
        self.assertIn("playbackHomeSlot.widthAnchor.constraint(equalTo: stack.widthAnchor)", CONTROLLER)
        self.assertIn("playbackHomeSlot.heightAnchor.constraint(equalToConstant: 80)", CONTROLLER)
        self.assertIn("ConnectionControlLayer(button: startButton, homeSlot: playbackHomeSlot)", CONTROLLER)


if __name__ == "__main__":
    unittest.main(verbosity=2)
