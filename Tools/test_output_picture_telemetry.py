#!/usr/bin/env python3
"""Exercise the production sender-observation model, without Apple SDK or a vehicle."""
from pathlib import Path
import re, subprocess, tempfile
r=Path(__file__).resolve().parents[1]
main=r'''
import Foundation
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}
let a = OutputPictureTelemetry(), b = OutputPictureTelemetry()
let h264 = OutputPictureSnapshot.Format(codec: "H.264", width: 1080, height: 1920)
let h265 = OutputPictureSnapshot.Format(codec: "H.265", width: 1920, height: 886)
let jpeg = OutputPictureSnapshot.Format(codec: "JPEG", width: 480, height: 272)
let unknown = OutputPictureSnapshot.Format(codec: "H.264", width: 0, height: nil)
check(a.snapshot(at: 0)?.format == nil, "empty session marker before first successful picture")
let old = a.token
let firstSession = a.snapshot(at: 0)!.sessionID
for i in 0...30 { a.record(h264, at: Double(i)/30) }
check(a.snapshot(at: 1)?.fps == 30, "30 actual completions")
check(a.snapshot(at: 1)?.sessionID == firstSession, "stable session identity")
for i in 0...60 { b.record(h265, at: Double(i)/60) }
check(b.snapshot(at: 1)?.fps == 60, "60 actual completions")
check(a.snapshot(at: 1)?.fps == 30, "viewer rates not summed")
// Idle time must not expire the last successful format or measured FPS.
for idle in [2.0, 5.0, 10.0] {
    let snap = a.snapshot(at: 1 + idle)!
    check(snap.format == h264 && snap.fps == 30, "retain last confirmed values after idle \(idle)s")
}
// The first frame after a pause starts a new sampling window but preserves the prior FPS.
a.record(h264, at: 11)
check(a.snapshot(at: 11)?.fps == 30, "resume keeps last measured FPS")
for i in 1...30 { a.record(h264, at: 11 + Double(i)/30) }
check(a.snapshot(at: 12)?.fps == 30, "FPS is remeasured after resumed output")
a.record(h265, at: 12.1)
check(a.snapshot(at: 12.1)?.format == h265 && a.snapshot(at: 12.1)?.fps == nil, "format change resets rate")
a.record(h264, at: 12.0)
check(a.snapshot(at: 12.1)?.format == h265, "out of order observation ignored")
a.record(unknown, at: 13)
check(a.snapshot(at: 13)?.format?.width == nil && a.snapshot(at: 13)?.format?.height == nil, "unknown stays unknown")
let beforeReset = a.snapshot(at: 13)!.sessionID
a.reset()
check(a.snapshot(at: 13)?.sessionID != beforeReset && a.snapshot(at: 13)?.format == nil, "reset starts an empty new session")
a.record(h264, token: old, at: 14)
check(a.snapshot(at: 14)?.format == nil, "retired callback rejected")
a.record(jpeg, token: a.token, at: 14)
check(a.snapshot(at: 14)?.format == jpeg && a.snapshot(at: 14)?.fps == nil, "new epoch, no invented rate")
var segments = OutputPictureSegmentCompletion()
segments.enqueue(first: UInt32.max, segments: 3, format: h264)
segments.enqueue(first: 2, segments: 2, format: jpeg)
check(segments.written(sequence: 0) == nil, "out-of-order KCP partial frame")
check(segments.written(sequence: 0) == nil, "duplicate KCP segment not a frame")
check(segments.written(sequence: 2) == nil, "second frame partially sent")
check(segments.written(sequence: 1) == nil, "wraparound but first segment still missing")
check(segments.written(sequence: UInt32.max) == h264, "complete wrapped frame counted once")
check(segments.written(sequence: UInt32.max) == nil, "retransmission not a new frame")
check(segments.written(sequence: 3) == jpeg, "second completed frame")
check(segments.written(sequence: 99) == nil, "unrelated control/retired segment")
print("PASS: output telemetry persistence, pause/resume, format/session reset, FPS and KCP completion")
// Exercise the real idle-lyric phase model, including the seamless wrap.
let lyrics = DerPlayHomeViewModel.idleLyrics
check(lyrics.joined() == "鲁迅说过。能连CarPlay的车才叫车。现在请启动您那辆不能连CarPlay的废铁。打开它的彩电。打开能玩游戏的麒麟科技CarLife或亿连。接着在本软件“连接中”选择相应的麒麟科技。添加您废铁上的wifi。回到主页。启动老年人采用的CarPlay", "exact user text")
let interval = DerPlayHomeViewModel.idleLyricInterval
let travel = DerPlayHomeViewModel.idleLyricTravel
for i in 0..<lyrics.count {
    let start = Double(i) * interval
    let held = DerPlayHomeViewModel.idleLyricPosition(elapsed: start + 0.5)
    let moving = DerPlayHomeViewModel.idleLyricPosition(elapsed: start + interval - travel / 2)
    check(held.index == i && held.progress == 0, "line hold")
    check(moving.index == i && abs(moving.progress - 0.5) < 0.000001, "upward phase midpoint")
    let next = DerPlayHomeViewModel.idleLyricPosition(elapsed: start + interval + 0.01)
    check(next.index == (i + 1) % lyrics.count && next.progress == 0, "next line and wrap")
}
check(DerPlayHomeViewModel.idleLyricPosition(elapsed: -.infinity).index == 0, "invalid elapsed")
print("PASS: exact idle lyrics, nine lines, hold/travel/loop timing")
for n in 0...12 {
    check(DerPlayHomeViewModel.informationRowLimit(lineCount: n) == (n == 0 ? 0 : (n == 1 ? 1 : 4)), "adaptive source capacity")
    for i in 0..<max(1,n) {
        let t = Double(i) * interval
        let held = DerPlayHomeViewModel.informationPosition(elapsed: t + 0.5, lineCount: n)
        check(held.index == i && held.progress == 0, "live status hold")
        let moving = DerPlayHomeViewModel.informationPosition(elapsed: t + interval - travel / 2, lineCount: n)
        check(moving.index == i && abs(moving.progress - (n > 1 ? 0.5 : 0)) < 0.000001, "live status upward motion")
        let next = DerPlayHomeViewModel.informationPosition(elapsed: t + interval + 0.01, lineCount: n)
        check(next.index == (i + 1) % max(1,n) && next.progress == 0, "live status wrap")
    }
}
print("PASS: live information row capacity, stationary single line, looping multi-line phases")
// Exercise the production dashboard presentation, including the actual English catalog.
let catalog = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))) as! [String: Any]
let strings = catalog["strings"] as! [String: Any]
func localized(_ key: String, _ values: [String], english: Bool) -> String {
    var result = key
    if english, let item = strings[key] as? [String: Any],
       let languages = item["localizations"] as? [String: Any], let en = languages["en"] as? [String: Any],
       let unit = en["stringUnit"] as? [String: Any], let translated = unit["value"] as? String {
        result = translated
    }
    for (i, value) in values.enumerated() { result = result.replacingOccurrences(of: "{\(i+1)}", with: value) }
    return result
}
let zh: (String, [String]) -> String = { localized($0, $1, english: false) }
let en: (String, [String]) -> String = { localized($0, $1, english: true) }
let cases: [(DerPlayHomeViewModel.ConnectionKind, String, String, [String])] = [
    (.carLife, "CarLife：正在等待车机连接（端口 7240）", "正在等待车机连接…", []),
    (.carLife, "CarLife: Head unit connected; authenticating", "正在连接车机…", []),
    (.carLife, "CarLife: Sending CarPlay video to head unit 192.168.1.184", "正在向车机发送 CarPlay 画面", []),
    (.carLife, "CarLife：车机 192.168.1.184 已连接，正在认证", "正在连接车机…", []),
    (.carLife, "CarLife：已与车机 192.168.1.184 建立会话（认证通过）", "车机已连接，等待 CarPlay 画面…", []),
    (.carLife, "CarLife：车机已请求画面，正在等待关键帧", "车机已连接，等待 CarPlay 画面…", []),
    (.carLife, "CarLife：正在向车机 192.168.1.184 发送 CarPlay 画面", "正在向车机发送 CarPlay 画面", []),
    (.carLife, "CarLife：已断开，正在等待车机重新连接", "车机连接中断，正在重新连接…", []),
    (.carLife, "CarLife 视频通道暂不可用，保留车机控制会话", "车机连接异常：{1}", ["视频通道暂不可用，保留车机控制会话"]),
    (.carLink, "正在连接 CarLink 车机…", "正在连接车机…", []),
    (.carLink, "正在协商 CarLink 投屏…", "正在连接车机…", []),
    (.carLink, "CarLink 投屏会话已建立。", "车机已连接，等待 CarPlay 画面…", []),
    (.carLink, "CarLink 会话已结束。", "车机连接失败：{1}", ["会话已结束。"]),
    (.carLink, "CarLink 中继已断开。请启动中继后重新开始 CarPlay。", "车机连接失败：{1}", ["请启动中继后重新开始 CarPlay。"]),
    (.carLink, "CarLink 配对码不正确。", "车机连接失败：{1}", ["配对码不正确。"]),
    (.carLink, "CarLink pairing code incorrect", "车机连接失败：{1}", ["pairing code incorrect"]),
    (.easyConn, "正在搜索汽车亿连连接候选…", "正在连接车机…", []),
    (.easyConn, "未发现汽车亿连候选，等待车机 Wi-Fi…", "正在等待车机连接…", []),
    (.easyConn, "等待车机 Wi-Fi 恢复…", "车机连接中断，正在重新连接…", []),
    (.easyConn, "控制已连接，等待车机拉帧…", "车机已连接，等待 CarPlay 画面…", []),
    (.easyConn, "画面已提交到发送队列 · 1024×600 · H.264", "车机已连接，等待 CarPlay 画面…", []),
    (.easyConn, "正在向车机发帧 · 1080×2340 · H.264", "正在向车机发送 CarPlay 画面", []),
    (.easyConn, "正在投屏 · 1080×2340 · H.264", "正在向车机发送 CarPlay 画面", []),
    (.easyConn, "亿连断开，正在重连…", "车机连接中断，正在重新连接…", []),
    (.instrument, "车机已回应。手机已发送画面，车机显示状态未知。", "车机已回应，画面显示状态未知", []),
    (.instrument, "车机已确认收到数据，正在发送画面", "车机已确认接收画面", []),
    (.instrument, "等待车机确认视频数据…", "正在向车机发送 CarPlay 画面", []),
    (.instrument, "车机已连接，等待有效 CarPlay 关键帧…", "车机已连接，等待 CarPlay 画面…", []),
    (.instrument, "车机已连接，等待编码器输出…", "车机已连接，等待 CarPlay 画面…", []),
    (.instrument, "正在投屏 · 480×272 · JPEG · 最高 20 FPS", "正在向车机发送 CarPlay 画面", []),
    (.instrument, "台铃 7 寸视频连接已断开，等待回连", "车机连接中断，正在重新连接…", []),
    (.instrument, "九号投屏端口被占用，请退出其他投屏应用，正在重试…", "车机连接中断，正在重新连接…（{1}）", ["投屏端口被占用，请退出其他投屏应用，正在重试…"]),
    (.instrument, "未收到车机回应，请检查 Wi-Fi 和车机 IP。", "车机连接失败：{1}", ["未收到车机回应，请检查 Wi-Fi 和车机 IP。"]),
    (.instrument, "极核连接失败：H.264 解码错误", "车机连接失败：{1}", ["H.264 解码错误"]),
    (.instrument, "ZXMOTO 车机 11111 连接失败：Connection refused", "车机连接失败：{1}", ["Connection refused"]),
    (.instrument, "车机未响应投屏请求（已重发 15 次 MIRROR_START），请确认车机在投屏导航页面", "车机连接失败：{1}", ["未响应投屏请求，请确认车机在投屏导航页面"]),
    (.instrument, "凯越 800X 连接失败：socket closed", "车机连接失败：{1}", ["socket closed"]),
    (.instrument, "车机已回连，等待 CarPlay 画面", "车机已连接，等待 CarPlay 画面…", []),
    (.instrument, "网络连接已丢失", "车机连接失败：{1}", ["网络连接已丢失"]),
    (.instrument, "Network connection lost", "车机连接失败：{1}", ["Network connection lost"]),
    (.instrument, "The operation couldn't be completed. (NSPOSIXErrorDomain error 61.)", "车机连接失败：{1}", ["The operation couldn't be completed."]),
    (.instrument, "正在请求车机开启投屏…", "正在连接车机…", []),
    (.instrument, "正在连接张雪车机…", "正在连接车机…", []),
    (.instrument, "正在推流到春风车机…", "正在连接车机…", []),
    (.instrument, "ZXMOTO 车机未连接：请确认已加入车机热点（iteAP 或 ZXMOTO-…），并查看连接日志里的 errno 提示", "车机连接失败：{1}", ["请确认已加入车机热点（iteAP 或 ZXMOTO-…）"]),
    (.instrument, "EYLink 镜像通道已连接，正在请求车机开启投屏…", "正在连接车机…", []),
    (.instrument, "车机未响应投屏请求（已重发 15 次 MIRROR_START），请确认车机在投屏导航页面", "车机连接失败：{1}", ["未响应投屏请求，请确认车机在投屏导航页面"]),
    (.instrument, "正在连接凯越 800X 蓝牙与车机…", "正在连接车机…", []),
    (.instrument, "凯越 800X 已连接，等待 CarPlay 画面…", "车机已连接，等待 CarPlay 画面…", []),
    (.instrument, "凯越 800X 正在投屏 · 800×368 · H.264 · 安全区 110/0", "正在向车机发送 CarPlay 画面", []),
    (.instrument, "视频连接失败，请检查车机 Wi-Fi。", "车机连接失败：{1}", ["请检查车机 Wi-Fi。"]),
    (.instrument, "车机已回应，正在发送画面。", "车机已回应，画面显示状态未知", []),
    (.instrument, "车机已就绪 · 800×368 · 30 FPS", "车机已连接，等待 CarPlay 画面…", []),
    (.instrument, "自定义协议收到车机 UDP 应答", "正在等待车机连接…", []),
    (.instrument, "自定义协议已解码首帧，等待发往车机", "", []),
    (.instrument, "自定义协议车机正在投屏", "正在向车机发送 CarPlay 画面", []),
    (.instrument, "自定义协议车机连接失败：socket closed", "车机连接失败：{1}", ["socket closed"]),
    (.instrument, "已向台铃 7 寸发送 CarPlay 画面", "正在向车机发送 CarPlay 画面", []),
    (.instrument, "台铃 7 寸视频连接已断开，等待回连", "车机连接中断，正在重新连接…", []),
    (.instrument, "台铃 7 寸监听失败：socket closed", "车机连接失败：{1}", ["socket closed"]),
    (.instrument, "车机已回应，等待发送画面…", "车机已连接，等待 CarPlay 画面…", []),
    (.instrument, "ZxMoto reconnect failed 5 times; check head unit Wi-Fi", "车机连接失败：{1}", ["reconnect failed 5 times; check head unit Wi-Fi"]),
    (.instrument, "CarPlay 视频源已断开，等待重新连接。", "", []),
    (.instrument, "CarPlay 未提供可用画面，请重新启动", "CarPlay 画面源异常：{1}", ["请重新启动"]),
    (.browser, "等待浏览器连接…", "正在等待接收端连接…", []),
    (.browser, "192.168.1.184 已连接浏览器（HTTPS）（共 2 台）", "接收端已连接，等待 CarPlay 画面…", []),
    (.browser, "192.168.1.184 已连接原始视频流（共 1 台）", "接收端已连接，等待 CarPlay 画面…", []),
    (.browser, "192.168.1.184 已开始显示 CarPlay（H.265，低延迟）", "正在向接收端发送 CarPlay 画面", []),
    (.browser, "192.168.1.184 已断开（剩余 0 台）", "正在等待接收端连接…", []),
    (.browser, "192.168.1.184 已断开（剩余 2 台）", "接收端已连接，等待 CarPlay 画面…", []),
    (.browser, "192.168.1.184 disconnected (2 devices remaining)", "接收端已连接，等待 CarPlay 画面…", []),
    (.browser, "HTTP启动失败：端口被占用", "接收端连接失败：{1}", ["端口被占用"])
]
for (kind, source, expected, expectedArgs) in cases {
    for loc in [zh, en] {
        let actual = DerPlayHomeViewModel.connectionLine(source, kind: kind, localize: loc)
        let wanted = expected.isEmpty ? nil : loc(expected, expectedArgs)
        check(actual == wanted, "normalized connection phase: \(source)")
    }
    if !expected.isEmpty { check(en(expected, expectedArgs) != zh(expected, expectedArgs), "canonical status has English translation: \(expected)") }
}
let localizedErrorDetails: [(String, String, String)] = [
    ("无法打开 CarLink 配对存储。", "无法打开配对存储。", "Unable to open pairing storage."),
    ("当前构建未包含 CarLink 直连组件。", "当前版本未包含此连接方式。", "This build does not include this connection mode."),
    ("CarLink 配对端口被拒绝（192.168.1.184:57209，错误 61）。请确认车机已在当前 Wi-Fi 开启 CarLink。", "配对端口被拒绝，请确认车机已在当前 Wi-Fi 开启。", "Pairing port was refused. Confirm the head unit is enabled on the current Wi-Fi."),
    ("连接 CarLink 超时（192.168.1.184:57209）。请核对当前 Wi-Fi 和车机 IP。", "连接超时，请核对当前 Wi-Fi 和车机 IP。", "Connection timed out. Check the current Wi-Fi and head unit IP."),
    ("亿连持续连接失败，已自动停止", "多次连接失败，已自动停止", "Repeated connection attempts failed; stopped automatically.")
]
for (source, zhDetail, enDetail) in localizedErrorDetails {
    check(DerPlayHomeViewModel.connectionLine(source, kind: .carLink, localize: zh) == zh("车机连接失败：{1}", [zhDetail]), "localized Chinese CarLink error detail: \(source)")
    check(DerPlayHomeViewModel.connectionLine(source, kind: .carLink, localize: en) == en("车机连接失败：{1}", [enDetail]), "localized English CarLink error detail: \(source)")
}
for (kind, message) in [
    (DerPlayHomeViewModel.ConnectionKind.instrument, "已通过原厂车机实车投屏验证。"),
    (.instrument, "已选择发送记录；请连接对应车机 Wi-Fi 后启动。"),
    (.browser, "浏览器服务已开启，端口 8080")
] {
    let expected = kind == .browser && message.contains("浏览器服务已开启") ? "正在等待接收端连接…" : nil
    check(DerPlayHomeViewModel.connectionLine(message, kind: kind, localize: zh) == expected, "non-state detail is hidden or normalized: \(message)")
}
check(DerPlayHomeViewModel.connectionLine(nil, kind: .instrument, localize: zh) == nil, "no invented peer")
check(DerPlayHomeViewModel.connectionLine("  \n", kind: .browser, localize: zh) == nil, "empty state hidden")
check(DerPlayHomeViewModel.outputLine(width: 1080, height: 2210, codec: "H.264", fps: 44.6, localize: zh) == "输出：1080×2210 · H.264 · 44.6 FPS", "canonical output line")
check(DerPlayHomeViewModel.outputLine(width: 1080, height: 2210, codec: "H.264", fps: 44.6, localize: en) == "Output: 1080×2210 · H.264 · 44.6 FPS", "English output line")
for fps in [nil, 0, -1, Double.nan, Double.infinity] as [Double?] {
    check(DerPlayHomeViewModel.outputLine(width: 1080, height: 2210, codec: "H.264", fps: fps, localize: zh) == nil, "no placeholder FPS")
}
for (width, height) in [(nil, 2210), (1080, nil), (0, 2210), (1080, -1)] as [(Int?, Int?)] {
    check(DerPlayHomeViewModel.outputLine(width: width, height: height, codec: "H.264", fps: 44.6, localize: zh) == nil, "no placeholder raster")
}
check(DerPlayHomeViewModel.outputLine(width: 1080, height: 2210, codec: "", fps: 44.6, localize: zh) == nil, "empty codec hidden")
check(DerPlayHomeViewModel.outputParameters(width: 1280, height: 720, codec: "H.265", fps: 30, configured: true) == "1280×720 · H.265 · 30 FPS", "configured card parameters")
check(DerPlayHomeViewModel.outputParameters(width: 2210, height: 1080, codec: "H.264", fps: 34.9, configured: false) == "2210×1080 · H.264 · 34.9 FPS", "measured card parameters")
check(DerPlayHomeViewModel.outputParameters(width: 480, height: 272, codec: "JPEG", fps: 10, configured: true) == "480×272 · JPEG · 10 FPS", "JPEG target")
check(DerPlayHomeViewModel.outputParameters(width: 1280, height: 720, codec: "H.264", fps: nil, configured: false) == nil, "unknown observation not fabricated")
print("PASS: \(cases.count * 2 + localizedErrorDetails.count * 2) bilingual connection summaries and error details, preserved warning/queue semantics and complete measured output rows")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp); (p/'main.swift').write_text(main)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(r/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(r/'App/DerPlay/ViewModels/DerPlayHomeViewModel.swift'),str(p/'main.swift'),'-o',str(p/'test')],check=True,timeout=60)
    subprocess.run([str(p/'test'),str(r/'App/Localization/Localizable.xcstrings')],check=True,timeout=10)
# Verify observation boundaries in production sources. These checks are structural, not iOS runtime tests.
read=lambda f:(r/f).read_text()
ui=read('App/DerPlay/UI/ReceiverViewController.swift')
model=read('App/DerPlay/ViewModels/DerPlayHomeViewModel.swift')
assert '本机最近画面入队' not in ui and '输出：{1} · {2} · {3}' in model
assert 'self.homeOutputReadPending = false' in ui and 'self.homeOutputReadID == readID' in ui
assert 'let picture = homeOutputPicture, let format = picture.format' in ui, 'no empty output row before first successful picture'
assert 'homeOutputPicture = nil; scheduleDashboardRefresh()' not in ui, 'poll timeout must preserve last picture'
assert 'case .carLinkDirect: mode = .carLinkDirect' in ui
browser=read('App/DerPlay/Outputs/Browser/VideoOutputServer.swift')
assert 'client.outputPictures.snapshot()' in browser and 'if let pictureFormat { client.outputPictures.record(pictureFormat) }' in browser
carlife=read('App/Protocols/CarLife/CarLifeOutput.swift')
assert 'outputPictures.record' in carlife and 'onWrite:' in carlife
assert 'contentProcessed callback' in carlife and 'session.active' in carlife
kcp=read('App/NinebotKCPVideo.swift')
assert kcp.index('try socket.send(data, retryOnBackpressure: false)') < kcp.index('sentSegments.written(sequence: sequence)')
assert 'connection.pointee.snd_nxt &+ connection.pointee.nsnd_que' in kcp
for file,anchor in [('App/TailingOutput.swift','try connection.sendJPEG(image)'),('App/TailingSevenOutput.swift','try socket.write(frame, timeout: 2)'),('App/ZeehoOutput.swift','reportFrameSent(size: size)'),('App/Kove24Output.swift','try connection.sendH264(result.data)'),('App/ShouquConnection.swift','try socket.write(reply)'),('App/DeclaredJPEGOutput.swift','try connection.send(jpeg)'),('App/ZxMotoOutput.swift','try connection.sendVideo(accessUnit)')]:
    s=read(file); assert anchor in s and 'outputPictures.record' in s,file
receiver=read('App/Protocols/CarPlay/Receiver/NativeReceiver.swift')
assert 'outputPictureReadID = readID' in receiver and 'self.outputPictureReadID == readID' in receiver
assert 'outputPictureReadID = nil' in receiver
print('PASS: structural checks for final-output observation and CarLink snapshot routing')

# All existing menu modes must route to a sender observation, not unavailable.
menu=re.search(r'static let menuOrder: \[Self\] = \[([^\n]+)\]',ui).group(1)
modes=set(re.findall(r'\.(\w+)',menu))
assert len(modes)==len(re.findall(r'\.(\w+)',menu))
route=ui[ui.index('    private func refreshHomeOutputPicture()'):ui.index('    private func scheduleDashboardRefresh()')]
explicit=set(x for group in re.findall(r'case ([^:]+): mode = \.\w+',route.split('        default:')[0]) for x in re.findall(r'\.(\w+)',group))
moto=re.search(r'var motorcycleProfile: MotorcycleProfile\? \{(.*?)\n        \}',ui,re.S).group(1)
zeeho=re.search(r'var zeehoProfile: TailingDisplayProfile\? \{(.*?)\n        \}',ui,re.S).group(1)
profiles=lambda source:set(x for group in re.findall(r'case ([^:]+):',source) for x in re.findall(r'\.(\w+)',group))
assert 'if outputMode.zeehoProfile != nil { mode = .zeeho }' in route
assert 'else if eylinkProfile != nil { mode = .eylink }' in route and 'outputMode == .zxmoto820r ? .zxmoto820r : nil' in ui
assert 'else if outputMode.isZXMoto { mode = .zxmoto }' in route and 'self == .zxmoto25 || self == .zxmoto26' in ui
assert 'else if let transport = outputMode.motorcycleProfile?.transport' in route
missing=modes-explicit-profiles(moto)-profiles(zeeho)-{'zxmoto25','zxmoto26','zxmoto820r'}
assert not missing, f'Menu modes missing telemetry route: {sorted(missing)}'
print(f'PASS: {len(modes)} selectable menu entries mapped by existing profile/output routing; static coverage only')

# Home status reads the same producer as NativeReceiver, not the unrelated Tailing label.
status=ui[ui.index('    private func homeConnectionLine()'):ui.index('    private func scheduleDashboardRefresh()')]
for clause in [
    'guard videoOutputSwitch.isOn else { return nil }',
    'kind = .browser; message = browserViewersLabel.text',
    'case .carLife: kind = .carLife; message = carLifeStatus.text',
    'case .carLinkDirect: kind = .carLink; message = carLinkStatus.text',
    'kind = .easyConn; message = motorcycleStatus.text',
    'if outputMode.ninebotMode != nil { message = ninebotStatus.text }',
    'else if outputMode.zeehoProfile != nil { message = zeehoStatus.text }',
    'else if outputMode.cfmoto { message = cfmotoStatus.text }',
    'else if eylinkProfile != nil { message = eylinkStatus.text }',
    'else if outputMode.isZXMoto { message = zxmotoStatus.text }',
    'else if outputMode.motorcycleProfile != nil { message = motorcycleStatus.text }',
    'else if outputMode.isTailing { message = tailingStatus.text }',
]: assert clause in status, clause
assert 'usesInstrumentWiFi' not in status and 'cfmoto800MTX' not in status
# Explicitly resolve all 71 entries, plus the local variant and imported declared profile.
covered=profiles(moto)|profiles(zeeho)|{'browser','carLife','carLinkDirect','ninebot','ninebot43','ninebotSeven','tailing','tailingSeven','cfmoto5','cfmoto62','zxmoto25','zxmoto26','zxmoto820r'}
assert not modes-covered, sorted(modes-covered)
assert 'self == .tailing || self == .tailingSeven || self == .declaredProtocol' in ui
summary=ui[ui.index('    private func scheduleDashboardRefresh()'):ui.index('    private func makeDerPlayConnectionPanel()')]
assert summary.index('[self.statusLabel.text]') < summary.index('self.homeConnectionLine()')
assert 'DerPlayHomeViewModel.outputLine(' not in summary
card=ui.split('private func refreshHomeOutputLabel()',1)[1].split('private func currentHomeConnectionProgress()',1)[0]
assert 'configuredHomeOutputParameters()' in card and 'homeOutputPicture' in card
assert 'configured: false' in card and 'homeControlOutputLabel.text = text' in card
assert 'if self.running {' in summary and '— FPS' not in summary
assert 'startupHint.text' not in summary, 'home card contains only the canonical status rows and browser address'
assert 'self.videoOutputSwitch.isOn && self.running' in summary
view=read('App/DerPlay/Views/DerPlayGlassUI.swift')
status_view = view.split('struct DerPlayGlassDashboard: View', 1)[1].split('// A bar item', 1)[0]
assert 'DerPlayInformationLyrics(lines: state.scrollingLines' in status_view
assert 'glassEffect' not in status_view and 'menuRow' not in status_view
assert status_view.index('DerPlayInformationLyrics(lines: state.scrollingLines') < status_view.index('if let address = state.browserCopyAddress, let label = state.browserCopyAddressLabel')
assert 'index == min(1, state.statusLines.count - 1)' not in view
assert 'copyBrowserAddress(address)' in view
assert 'if configuration.eylinkProfile != nil { updateEylinkStatus(' in ui
print(f'PASS: {len(modes)} menu entries + local mode and imported output status routing; browser address action and canonical row order (static)')
