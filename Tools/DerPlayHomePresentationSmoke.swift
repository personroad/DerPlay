import Foundation

@main struct DerPlayHomePresentationSmoke {
    static func main() {
        let model = DerPlayHomeViewModel()
        var count = 0
        func expect(_ value: Bool, _ name: String) {
            precondition(value, name); count += 1
        }
        for running in [false, true] {
            for waiting in [false, true] {
                expect(model.playbackIsActive(running: running, waitingForNetwork: waiting) == (running || waiting), "playback state")
                expect(model.idlePreviewMessageKey(running: running, waitingForNetwork: waiting) ==
                       (running || waiting ? "正在启动 CarPlay…" : "等待启动 CarPlay"), "idle preview message")
            }
        }
        let choices: [String?] = [nil, "", " \n", "准备就绪", "已停止", "视频显示异常", "  视频显示异常\n", "连接较久", "连接较久\n", "正在显示 CarPlay"]
        for first in choices {
            for second in choices {
                let input = [first, second]
                let expected = input.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                let result = model.statusLines(input)
                expect(result == (expected.count == 2 && expected[0] == expected[1] ? [expected[0]] : expected), "status ordering and duplicate suppression")
            }
        }
        expect(model.statusLines(["需要导入 MFi 身份", nil]) == ["需要导入 MFi 身份"], "missing identity message retained")
        expect(model.statusLines(["准备就绪", "连接较久", "准备就绪"]) == ["准备就绪", "连接较久"], "stable first occurrence")
        print("PASS \(count) home presentation assertions")
    }
}
