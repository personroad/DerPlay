import AVKit

// No receiver dependency or second session. The host provides weak callbacks
// to its existing commands and the existing AirPlay route picker.
@MainActor struct DerPlayHomeActions {
    let settings: () -> Void
    let connection: () -> Void
    let importCertificate: () -> Void
    let copyBrowserAddress: (String) -> Void
    let airPlayPicker: AVRoutePickerView
}
