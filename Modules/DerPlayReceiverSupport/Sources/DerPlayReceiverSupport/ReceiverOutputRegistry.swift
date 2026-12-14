/// Bundled output compatibility order. DerPlayCore owns lifecycle execution;
/// AppHost supplies concrete transport callbacks.
public enum ReceiverOutputRegistry {
    public enum Provider: CaseIterable, Hashable {
        case browser, carLife, zeeho, zeeho62, ninebot, kove24, kove800XEY
        case koveVideoLease, motorcycle, motorcyclePXC, cfmoto, cfmoto5, cfmoto62
        case eylink, tailing, tailingSeven, declaredJPEG, zxmoto, carLinkDirect, carLinkRelay
    }

    // Startup groups may select multiple concrete stop providers. In particular,
    // a failed or partially started output must still be stopped unconditionally.
    public static let startupOrder: [Provider] = [.zeeho, .cfmoto, .motorcycle, .eylink, .ninebot, .declaredJPEG, .tailingSeven, .tailing, .zxmoto, .carLife, .carLinkDirect, .carLinkRelay, .browser]
    public static let shutdownOrder: [Provider] = [.browser, .carLife, .zeeho, .zeeho62, .ninebot, .kove24, .kove800XEY, .koveVideoLease, .motorcycle, .motorcyclePXC, .cfmoto5, .cfmoto62, .eylink, .tailing, .tailingSeven, .declaredJPEG, .zxmoto, .carLinkDirect, .carLinkRelay]

}
