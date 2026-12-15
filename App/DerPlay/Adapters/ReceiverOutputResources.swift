import Foundation
import DerPlayCore
import DerPlayReceiverSupport

/// AppHost assembly only. Core retains the concrete resources through OutputLifecycle.
/// Eager and lazy construction match the previous receiver fields; queue-bound
/// engines continue to be created only on first use. No extra queues or buffering.
final class ReceiverOutputResources {
    private let queue: DispatchQueue
    let videoOutput = VideoOutputServer(makeViewerFlow: { ViewerOutputFlow() })
    let carLife = CarLifeOutput()
    let zeeho = ZeehoOutput()
    lazy var zeeho62 = Zeeho62Legacy.ReconnectingOutput(queue: queue)
    let ninebot = NinebotOutput()
    let motorcycle = MotorcycleOutput(name: "motorcycle", makeInputFlow: { VideoOutputFlow() })
    let kove24 = KoveOutput()
    let kove800XEY = Kove800XEYOutput()
    let koveVideoSource = ProjectionSourceLease()
    let motorcyclePXC = CfmotoOutput(name: "motorcycle-pxc", makeInputFlow: { VideoOutputFlow() })
    let cfmoto5 = CfmotoOutput(name: "cfmoto5", makeInputFlow: { VideoOutputFlow() })
    let cfmoto62 = CfmotoOutput(name: "cfmoto62", makeInputFlow: { VideoOutputFlow() })
    let eylink = EylinkOutput()
    let tailing = TailingOutput()
    let tailingSeven = TailingSevenOutput()
    let zxmoto = ZxMotoOutput()
    lazy var carLinkDirect = CarLinkDirect(queue: queue)
    lazy var carLink = CarLinkRelay(queue: queue)
    let declaredJPEG = DeclaredJPEGOutput()

    init(queue: DispatchQueue) { self.queue = queue }

    func makeLifecycle() -> OutputLifecycle<ReceiverOutputRegistry.Provider, ReceiverOutputResources> {
        OutputLifecycle(resources: self, startupOrder: ReceiverOutputRegistry.startupOrder,
            shutdownOrder: ReceiverOutputRegistry.shutdownOrder, shutdownActions: [
                .browser: { $0.videoOutput.stop() },
                .carLife: { $0.carLife.stop() },
                .zeeho: { $0.zeeho.stop() },
                .zeeho62: { $0.zeeho62.stop() },
                .ninebot: { $0.ninebot.stop() },
                .kove24: { $0.kove24.stop() },
                .kove800XEY: { $0.kove800XEY.stop() },
                .koveVideoLease: { $0.koveVideoSource.invalidate() },
                .motorcycle: { $0.motorcycle.stop() },
                .motorcyclePXC: { $0.motorcyclePXC.stop() },
                .cfmoto5: { $0.cfmoto5.stop() },
                .cfmoto62: { $0.cfmoto62.stop() },
                .eylink: { $0.eylink.stop() },
                .tailing: { $0.tailing.stop() },
                .tailingSeven: { $0.tailingSeven.stop() },
                .declaredJPEG: { $0.declaredJPEG.stop() },
                .zxmoto: { $0.zxmoto.stop() },
                .carLinkDirect: { $0.carLinkDirect.stop() },
                .carLinkRelay: { $0.carLink.stop() }
            ])
    }
}
