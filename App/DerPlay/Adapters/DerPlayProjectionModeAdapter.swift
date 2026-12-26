import Foundation
import DerPlayIntegrationContracts

/// App-owned adapter: the upstream profile enum is translated into a stable, UI-neutral contract.
/// Keep DerPlay naming, experimental labels and menu ordering outside the CarWithin core.
extension MotorcycleProfile: ProjectionModeProviding {
    var projectionModeID: ProjectionModeID { ProjectionModeID(rawValue) }
    var projectionModeTitle: String { title }
    var projectionModeDetail: String { detail }
    var projectionModeFamily: ProjectionModeFamily {
        if isAutomotiveEasyConn || isGenericEasyConn { return .easyConn }
        return .vehicleSpecific
    }
    var projectionModeIsExperimental: Bool { isExperimental }
}

enum DerPlayProjectionModeCatalog {
    static var descriptors: [ProjectionModeDescriptor] {
        ProjectionModeCatalog.snapshot(from: MotorcycleProfile.allCases)
    }
}
