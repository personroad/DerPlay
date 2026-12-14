import Foundation

/// Existing single outstanding control read on the injected owner queue.
/// The read implementation must complete asynchronously (as NWConnection does).
/// A stale completion does not dispatch data, start another read or retire a
/// replacement session. Process terminal bytes before completing, as before.
public enum ControlConnectionIO {
    public typealias Completion = (Data?, Bool, Error?) -> Void
    public static func receive(read: @escaping (@escaping Completion) -> Void,
                               isCurrent: @escaping () -> Bool,
                               process: @escaping (Data) throws -> Void,
                               finish: @escaping () -> Void,
                               reject: @escaping (Error) -> Void) {
        read { data, complete, error in
            guard isCurrent() else { return }
            do {
                if let data, !data.isEmpty { try process(data) }
                if complete || error != nil { finish() }
                else { receive(read: read, isCurrent: isCurrent, process: process, finish: finish, reject: reject) }
            } catch {
                reject(error); finish()
            }
        }
    }
}
