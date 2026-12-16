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

    /// Pure AppHost-to-support selection input. Address resolution remains in
    /// AppHost; this type owns only the stable provider activation policy/order.
    public struct Selection: Equatable {
        public let zeeho: Bool
        public let cfmoto: Bool
        public let motorcycle: Bool
        public let eylink: Bool
        public let ninebot: Bool
        public let declaredJPEG: Bool
        public let tailingSeven: Bool
        public let tailing: Bool
        public let zxmoto: Bool
        public let carLife: Bool
        public let carLinkDirect: Bool
        public let carLinkRelay: Bool
        public let browser: Bool

        public init(zeeho: Bool, cfmoto: Bool, motorcycle: Bool, eylink: Bool, ninebot: Bool,
                    declaredJPEG: Bool, tailingSeven: Bool, tailing: Bool, zxmoto: Bool,
                    carLife: Bool, carLinkDirect: Bool, carLinkRelay: Bool, browser: Bool) {
            self.zeeho = zeeho
            self.cfmoto = cfmoto
            self.motorcycle = motorcycle
            self.eylink = eylink
            self.ninebot = ninebot
            self.declaredJPEG = declaredJPEG
            self.tailingSeven = tailingSeven
            self.tailing = tailing
            self.zxmoto = zxmoto
            self.carLife = carLife
            self.carLinkDirect = carLinkDirect
            self.carLinkRelay = carLinkRelay
            self.browser = browser
        }

        /// Returns only active startup groups in the historical compatibility order.
        public var providers: [Provider] {
            startupOrder.filter { provider in
                switch provider {
                case .zeeho: return zeeho
                case .cfmoto: return cfmoto
                case .motorcycle: return motorcycle
                case .eylink: return eylink
                case .ninebot: return ninebot
                case .declaredJPEG: return declaredJPEG
                case .tailingSeven: return tailingSeven
                case .tailing: return tailing
                case .zxmoto: return zxmoto
                case .carLife: return carLife
                case .carLinkDirect: return carLinkDirect
                case .carLinkRelay: return carLinkRelay
                case .browser: return browser
                case .zeeho62, .kove24, .kove800XEY, .koveVideoLease, .motorcyclePXC, .cfmoto5, .cfmoto62:
                    return false
                }
            }
        }
    }
}
