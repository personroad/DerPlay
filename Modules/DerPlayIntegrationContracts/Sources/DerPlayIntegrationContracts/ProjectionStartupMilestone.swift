/// Diagnostic transport progress is not authentication or a decoded picture.
public enum ProjectionStartupMilestone: Int, Sendable {
    case controlTCP, record, screenSetup, videoTCP
}
