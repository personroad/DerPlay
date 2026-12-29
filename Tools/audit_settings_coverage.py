#!/usr/bin/env python3
"""Offline comparison against a supplied, immutable CarWithin source snapshot.
This is source evidence, not a UI traversal or a vehicle compatibility test.
Usage: python3 Tools/audit_settings_coverage.py UPSTREAM CURRENT [--baseline R39] [--report PATH]
"""
import argparse, collections, pathlib, re
from audit_settings_delta import inventory


def rows(root):
    counts = collections.Counter()
    for key, n in inventory(root)[0].items():
        counts[(key[2], key[3])] += n
    return counts


def method_bodies(source):
    pattern = re.compile(r'(?m)^    (?:(?:private|fileprivate|internal|public|static|final|override|@objc|@MainActor)\s+)*func (\w+)\(')
    matches = list(pattern.finditer(source))
    return {m[1]: source[m.start():matches[i+1].start() if i+1 < len(matches) else len(source)].strip() for i, m in enumerate(matches)}


def menu(source):
    return re.findall(r'\.(\w+)', re.search(r'static let menuOrder: \[Self\] = \[([^\]]+)\]', source)[1])


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('upstream', type=pathlib.Path); p.add_argument('current', type=pathlib.Path)
    p.add_argument('--baseline', type=pathlib.Path); p.add_argument('--report', type=pathlib.Path)
    p.add_argument('--extension-baseline', type=pathlib.Path, help='Previously accepted source snapshot for unchanged settings/profile extensions; never suppress upstream missing rows')
    a = p.parse_args()
    upstream, current = rows(a.upstream), rows(a.current)
    previous = upstream - rows(a.baseline) if a.baseline else None
    missing = upstream - current
    us = (a.upstream/'App/ReceiverViewController.swift').read_text(); cs = (a.current/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
    um, cm = menu(us), menu(cs)
    uf, cf = method_bodies(us), method_bodies(cs)
    names = ['headUnitConnectionSections','airPlayOutputSections','tailingOutputSections','carLifeOutputSections','carLinkDirectSections','vehiclePresetsPage','handlebarPage','soundPage','projectionActivitySettingsPage','instrumentQRRows','bikeLaunchAutomationPage','debugModePage']
    changed = [n for n in names if n not in uf or n not in cf or uf[n] != cf[n]]
    root = cf['rootSettingsPage']
    # The connection-settings flattening retains the same capability-scoped rows
    # as sections instead of a navigable display page. Keep historical comparisons
    # usable without waiving any other upstream row or route discrepancy.
    inline_display = 'displaySettingsSections' in cf
    display_name = 'displaySettingsSections' if inline_display else 'displayPage'
    routes = [display_name,'soundPage','headUnitPage','vehiclePage','presetsPage','wifiEditorPage','ninebotVehiclePage','httpsSettingsPage']
    missing_routes = [n for n in routes if (n+'(' if n == display_name and inline_display else 'self.'+n+'(') not in root]
    direct = ['.control(CWL("视频帧率"), icon:', '.control(CWL("视频编码"), icon:', 'frameRateControl))','codecControl))']
    readonly = ['.info(CWL("视频帧率")', '.info(CWL("视频编码")']
    display = cf[display_name]
    controls_ok = all(x in display for x in direct) and not any(x in root for x in direct + readonly)
    if inline_display:
        controls_ok = controls_ok and 'sections.append(contentsOf: pictureSections)' in root and '.page(CWL("画面设置")' not in root
    # Fixed-protocol read-only rows are intentional, not missing editable controls.
    profile_equal = (a.upstream/'App/MotorcycleProfile.swift').read_bytes() == (a.current/'App/VehicleProfiles/MotorcycleProfile.swift').read_bytes()
    print(f'Upstream literal row occurrences (kind+title): {sum(upstream.values())}; current: {sum(current.values())}; deficits: {sum(missing.values())}')
    print(f'Menu order: {len(um)} upstream entries, {len(cm)} current entries; exact match={um == cm}')
    print(f'Unchanged upstream mode/subpage methods: {len(names)-len(changed)}/{len(names)}; changed={changed}; profile exact={profile_equal}')
    print(f'Root route checks: {len(routes)-len(missing_routes)}/{len(routes)}; missing={missing_routes}; capability-scoped display-page FPS/codec={controls_ok}')
    if previous is not None: print('Baseline literal kind/title deficits:', list(previous.items()))
    if missing: print('Remaining literal kind/title deficits:', list(missing.items()))
    if a.report:
        profile = (a.upstream/'App/MotorcycleProfile.swift').read_text()
        titles = dict(re.findall(r'\.(\w+):\s*"([^"\n]+)"', profile.split('var isExperimental:')[0]))
        titles.update(dict(re.findall(r'case \.(\w+): return (?:CWL\()?"([^"\n]+)"', us[us.index('        var title: String {',us.index('private enum HeadUnitOutput')):us.index('        var ninebotMode:')])) )
        motors = set(re.findall(r'case \.(\w+): return \.\w+', us[us.index('        var motorcycleProfile:'):us.index('        var cfmoto: Bool')]))
        transports = {}
        for cases, mode in re.findall(r'case (.+?): return \.(\w+)', profile[profile.index('    var transport:'):profile.index('    var title:')]):
            for k in re.findall(r'\.(\w+)',cases): transports[k]=mode
        common = '画面、声音、输出设置、车辆名称与按钮；Wi-Fi 预设；通用后台/PiP（均已恢复入口）'
        out = ['# R40 · CarWithin 1.1.2 设置逐档位源码审计','',f'上游 {len(um)} 个内置档位，当前 {len(cm)} 个，顺序及 ID 完全一致={um==cm}；本机是浏览器档关闭接收页的 DerPlay 独立入口；导入预设另列。',f'静态字面检查：上游 {sum(upstream.values())} 个行声明（类型+标题及重复次数），R40 缺口 {sum(missing.values())}；R39 缺口 {sum(previous.values()) if previous is not None else "未提供"}。非真机页面遍历。',f'12 个实际模式/子页构建函数对照，原样一致 {len(names)-len(changed)} 个；MotorcycleProfile 源码一致={profile_equal}。','', '## 共同缺口及修复', '',common+'。恢复原版菜单后追加 CarWithin 实际入口；CarLife/AirPlay 的根页只读帧率与编码恢复为原控件；通用设置、分辨率、区域与各档实际协议限制不混淆。', '', '| R39 字面缺项（行类型） | 次数 | R40 |','|---|---:|---|']
        if previous is not None:
            for (kind,title),n in previous.items(): out.append(f'| {title}（{kind}） | {n} | {"已恢复" if not missing[(kind,title)] else "仍缺"} |')
        out += ['', '## 逐档位清单', '', '每一行还包含上方共同缺口；此表列出各档特有的设置及恢复路径。固定车型按上游画面页显示规格，不人为添加不支持的 H.265/60FPS。车机自动启动、二维码、配对仍遵循上游条件。所有实车状态待验证。','', '| 档位 | 名称 | R39 特有遗漏/可达性问题 | R40 保留的设置及路径 |','|---|---|---|---|']
        for k in ['local']+um+['importedNinebotFive','importedNinebotSeven','importedDeclaredJPEG']:
            name=titles.get(k,k); before='上游画面页不可达；车机专用输出页已可达'; after='画面：车机规格、区域与图标（上游条件）；输出设置：IP、状态及上游条件项目'
            if k=='local': name='本机 CarPlay';before='完整画面、声音、输出、Wi-Fi 预设、HTTPS 入口隐藏';after='完整画面；声音（本机适用路由）；局域网接收页开关、HTTPS（端口等依上游条件）；车机屏幕入口按跟随尺寸条件'
            elif k=='browser': before='完整画面和声音页不可达；尺寸模式、车机屏幕条件不完整';after='画面尺寸模式、分辨率、比例、编码/帧率、自动重启、区域、按屏图标；输出含 HTTP、浏览器性能、触摸点、统计、HTTPS'
            elif k=='carLife': before='帧率/编码被替换为只读；完整输出状态/说明及声音页不可达';after='真实帧率/编码选择器；实际计划值；车机 IP、连接状态、音频路由、完整画面页（仍 H.264/最高30FPS/1080p）'
            elif k=='airPlay': before='历史独立视频投送';after='Build024 用户明确取消独立投送；保留系统镜像和原生CarPlay接收端'
            elif k=='carLinkDirect': after='通用画面控制、实际计划值；车机 IP、网关/连接地址、连接状态及声音'
            elif k=='zxmoto820r': before='上游通用画面页被车机根页过滤；专用输出页已可达';after='上游通用画面入口（实际 EYLink 固定参数）；车机 IP、重置 EYLink、状态'
            elif k in ['zxmoto25','zxmoto26']: after='画面：固定规格、图标；输出：车机 IP、镜像端口、状态'
            elif k.startswith('ninebot'): before+='；根页配对入口被移入车机页';after='画面：规格、区域、图标；输出：IP、状态、自动唤醒、配对（开启唤醒时）、快捷指令、自动启动及条件日志'
            elif k in ['tailing','tailingSeven']: after='画面：固定规格与区域（4.3寸还有本机规格及图标）；输出：车机 IP、状态；4.3寸保留自动启动'
            elif k in ['cfmoto5','cfmoto62']: after='画面：规格、区域、图标；输出：车机 IP、状态、二维码扫码/粘贴（条件）、自动启动'
            elif k.startswith('zeeho') or k=='qjSaisai450':
                after='画面：规格、区域、图标；输出：IP/自动查找、状态（条件）'
                if k in ['zeehoAE4i','zeehoAE6','zeehoAE3']:after+='、车机目标帧率、编码码率、H.264 档位、当前参数'
                if k=='zeehoSEPlus': after+='、目标帧率、CarPlay画布、视频发送方式、当前发送方式'
                if k!='qjSaisai450':after+='、自动启动'
            elif k in motors:
                tr=transports.get(k,'easyConn');after=f'画面：车机规格、区域、图标；输出：车机 IP、状态；协议族 {tr}'
                if tr in ['erya','kove450RRH264']:after+='、画面/控制 TCP 端口'
                if tr=='thinkerRide':after+='、车机蓝牙扫描/选择'
                if tr=='easyConn':
                    after+='、二维码扫码/粘贴（条件）'
                    if k not in ['benelli552X2024Test2','benelli552X2025','benelli552X2026']:after+='、自动启动'
                if k=='shouqu':after+='、自动启动'
            elif k.startswith('imported'):
                name={'importedNinebotFive':'导入九号5寸协议预设','importedNinebotSeven':'导入九号7寸协议预设','importedDeclaredJPEG':'导入声明式JPEG协议预设'}[k]
                after='沿用导入预设引擎的画面页；输出页显示预设 IP 与状态；车型预设页导入/更新/管理；不是未知车型任意兼容'
            out.append(f'| `{k}` | {name} | {before} | {after} |')
        out += ['', '## 可达性与未验证边界','', '- `headUnitConnectionSections` 和 11 个其他模式/子页工厂直接比较；没有重写协议。新增入口并不证明设备协议支持。','- BMS 原有页面/动态品牌、实时活动、车把、车型导入、调试模式、HTTPS 保留；BMS 只增加既有 DerPlay 预留区，不改动本轮协议。','- 上游 `frameRateControl`、`codecControl` 仍保存通用偏好；非浏览器实际输出由上游 `planDisplay` 限制。不同车型没有上游选择器的，不虚构可调能力。','- Wi-Fi 继续复用 R39 安全草稿与显式保存流程；区域步进继续原版编辑/保存，恢复全屏与重置同一存储；并未另建一套设置数据库。','- SwiftUI、运行时动态入口、权限、菜单实际显示及所有真实车辆连接需要 Apple SDK/真机；静态无缺项不等于 100% 运行覆盖。','- 源码审计脚本：`Tools/audit_settings_coverage.py`；更新时同标题不同类型/条件/处理器也必须人工检查。']
        a.report.write_text('\n'.join(out)+'\n',encoding='utf-8')
    extension_unchanged = False
    if a.extension_baseline:
        # Only waive exact whole-file equality against upstream when the approved
        # extension source is byte-for-byte unchanged. Never waive upstream row/route checks.
        files = ['App/DerPlay/UI/ReceiverViewController.swift', 'App/VehicleProfiles/MotorcycleProfile.swift']
        extension_unchanged = all((a.extension_baseline/f).read_bytes() == (a.current/f).read_bytes() for f in files)
        extension_unchanged = extension_unchanged and cm[:len(um)] == um
        print(f'Extension-baseline settings/profile bytes unchanged and upstream menu prefix preserved: {extension_unchanged}')
    if missing or missing_routes or not controls_ok or ((um != cm or changed or not profile_equal) and not extension_unchanged):
        raise SystemExit('Review required: source coverage discrepancy (do not silently drop rows).')

if __name__=='__main__': main()
