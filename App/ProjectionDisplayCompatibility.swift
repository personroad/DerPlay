// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Historical product defaults and PNG eligibility, available with no local engine.
public enum ProjectionDisplayCompatibility {
    /// Touch slots declared in the descriptor. CarPlay Maps uses two for pinch and rotate.
    public static let touchContacts = 2
    public static let defaultWidthPhysicalMM = 200

    /// Width of a square PNG from its IHDR chunk; nil unless it is square and at most 192 px.
    public static func vehicleButtonSize(_ image: Data?) -> Int? {
        guard let png = image else { return nil }
        let bytes = [UInt8](png.prefix(24))
        guard bytes.count == 24, bytes[0] == 0x89, bytes[1] == 0x50 else { return nil }
        let width = bytes[16..<20].reduce(0) { $0 << 8 | Int($1) }, height = bytes[20..<24].reduce(0) { $0 << 8 | Int($1) }
        return width == height && (1...192).contains(width) ? width : nil
    }

}
