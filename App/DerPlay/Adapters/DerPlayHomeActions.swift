// No receiver dependency or second session. The host provides weak callbacks
// to its existing dashboard commands.
@MainActor struct DerPlayHomeActions {
    let importCertificate: () -> Void
    let copyBrowserAddress: (String) -> Void
}
