#!/usr/bin/env python3
"""Actual startup and fullscreen callback bodies with recording UIKit/timer fixtures.
No UIKit rendering or system transition is performed on this platform.
"""
from pathlib import Path
import subprocess, tempfile, sys
root=Path(__file__).resolve().parents[1]
source=Path(sys.argv[1]) if len(sys.argv)>1 else root/'App/DerPlay/UI/ReceiverViewController.swift'
src=source.read_text()
def part(a,b): return src[src.index(a):src.index(b,src.index(a))]
# The creation prefix is the only part of the exit-button factory under test;
# the actual rendering and UIKit anchors are deliberately not simulated.
button_prefix=part('    private func addFullscreenExitButton(to container: UIView) {','        let exit = UIButton(type: .system)')
button_prefix=button_prefix.split('{',1)[1]
fade=part('    private func refreshFullscreenExitButton()','    @objc private func hideFullscreen()')
cancel=part('    private func cancelNativeDismissal(','    private func finishNativeFullscreen(')
startup=part('            receiver.onProjectionVideoReady = {','            receiver.onListening = { [weak self] port in')
native_geometry=part('        controller.geometryTransitionChanged = {','        controller.systemDismissalWillBegin =')
root_geometry=part('        guard fullscreenController == nil, fullscreenContainer != nil else { return }','    private func finishHomeRootTransition(').rsplit('    }',1)[0]
stage=part('        sameDevice.onStage = {','        sameDevice.onLog =')
hint=part('    private func clearStartupHint()','    private func startAE6MemoryMonitorIfNeeded()')
fixture=r'''
import Foundation
func CWL(_ s:String)->String{s}
final class Timer {
    var fireDate=Date(), invalidated=false
    let callback:(Timer)->Void
    init(timeInterval:TimeInterval,repeats:Bool,block:@escaping(Timer)->Void){callback=block}
    func invalidate(){invalidated=true}
    // Force a previously captured callback to execute, even if invalidated.
    func deliver(){callback(self)}
}
struct RunLoop { enum Mode {case common}; static let main=RunLoop();func add(_ t:Timer,forMode:Mode){} }
class UIView {
    struct AnimationOptions:OptionSet {let rawValue:Int; static let beginFromCurrentState=Self(rawValue:1);static let allowUserInteraction=Self(rawValue:2)}
    static func animate(withDuration:Double,delay:Double,options:AnimationOptions,animations:()->Void){animations()}
}
final class UIButton {var alpha:Double=1}
final class Label {var text:String?;var isHidden=true}
final class Mode {var selectedSegmentIndex=1}
final class DispatchWorkItem {var cancelled=false;let body:()->Void;init(block:@escaping()->Void){body=block};func cancel(){cancelled=true}}
struct DispatchQueue {static let main=Self();func asyncAfter(deadline:DispatchTime,execute:DispatchWorkItem){};func async(execute:@escaping()->Void){} }
final class Surface {var superview:UIView?;var isUserInteractionEnabled=false;func releaseAllTouches(){}}
final class BMS {func collapseReservedDetails(){}}
final class Coordinator {let registered:Bool;var done:((Int)->Void)?;init(_ registered:Bool){self.registered=registered};func animate(alongsideTransition:((Int)->Void)?,completion:@escaping(Int)->Void)->Bool{if registered{done=completion};return registered}}
final class NativeVideoFullscreenController {let view=UIView();var geometryTransitioning=false;var systemDismissalDidSettle:((Bool)->Void)?;var geometryTransitionChanged:(()->Void)?}
final class Receiver {var onProjectionVideoReady:(()->Void)?}
final class SameDevice {var onStage:((String)->Void)?;var received=0;func didReceiveVideo(){received+=1}}
final class TaskToken {func cancel(){}}
final class Host {
    var fullscreenFadeTimer:Timer?,fullscreenExitButton:UIButton?
    var fullscreenLifecycle=DerPlayFullscreenLifecycle(),fullscreenController:NativeVideoFullscreenController?
    var rootFullscreenMask:Int?,videoSurface=Surface(),running=true,displayedVideo=true,fullscreenContainer:UIView?
    let antBMS=BMS()
    let modeControl=Mode(),statusLabel=Label(),startupHint=Label(),receiver=Receiver(),sameDevice=SameDevice()
    var sourceVideoReadyForAutomation=false,localStartupID:UUID?=UUID(),startupHintTask:DispatchWorkItem?,startupHintGeneration=UUID()
    var networkStartupTask:TaskToken?=TaskToken(),activity="",installs=0
    func log(_ s:String){};func updateCallContinuity(){};func updateProjectionActivity(_ phase:String){activity=phase}
    func updateFullscreenSurfaceGeometry(){};func hideFullscreen(){};func scheduleSettledPhysicalSafeAreaCapture(){}
    func bindGeometry(_ controller:NativeVideoFullscreenController){
        // NATIVE_GEOMETRY
    }
    func rootGeometry(_ coordinator:Coordinator){
        // ROOT_GEOMETRY
    }
    func installNativeFullscreenSurface(in container:UIView){installs+=1;videoSurface.superview=container;replaceButton()}
    func replaceButton(){
        // BUTTON_PREFIX
        fullscreenExitButton=UIButton();refreshFullscreenExitButton()
    }
    func refresh(){refreshFullscreenExitButton()}
    func cancel(_ c:NativeVideoFullscreenController,_ id:UUID){cancelNativeDismissal(c,exitID:id)}
    func bindStartup(){let startupID=localStartupID!,startupAt=ProcessInfo.processInfo.systemUptime
        // STARTUP
        // STAGE
    }
    func hint(){scheduleStartupHint()}
    // METHODS
}
func check(_ ok:Bool,_ msg:String){if !ok{print("FAIL: \(msg)");exit(1)}}
@main struct Main {
    static func main(){
        let group=CommandLine.arguments.last!
        if group=="fade" || group=="all" {
            let h=Host();h.replaceButton();let old=h.fullscreenExitButton!,t=h.fullscreenFadeTimer!
            h.replaceButton();let current=h.fullscreenExitButton!,fresh=h.fullscreenFadeTimer!
            check(t.invalidated && t !== fresh,"replacement must retire old timer")
            t.deliver();check(h.fullscreenFadeTimer === fresh && old.alpha==1 && current.alpha==1,"old timer cannot clear or fade new button")
            fresh.deliver();check(current.alpha==0.3 && h.fullscreenFadeTimer==nil,"new button fades normally")
            h.refresh();check(current.alpha==1 && h.fullscreenFadeTimer != nil,"touch refresh re-arms existing button")
            let active=h.fullscreenFadeTimer!;h.refresh();check(h.fullscreenFadeTimer === active,"ordinary touch reuses timer")
            print("PASS: exit button replacement, stale timer, fade and touch refresh")
        }
        if group=="touch" || group=="all" {
            var n=0
            for running in [false,true] {for displayed in [false,true] {for pending in [false,true] {for rotating in [false,true] {for moved in [false,true] {
                let h=Host(),c=NativeVideoFullscreenController();h.fullscreenController=c;h.running=running;h.displayedVideo=displayed;c.geometryTransitioning=rotating
                h.videoSurface.superview=moved ? UIView():c.view
                let id=h.fullscreenLifecycle.beginExit()!;if pending{_ = h.fullscreenLifecycle.deferStopIfTransitioning()}
                h.cancel(c,id)
                check(h.videoSurface.isUserInteractionEnabled == (running && displayed && !pending && !rotating),"cancelled exit must not enable stopped/transitioning input")
                check(h.fullscreenLifecycle.exitID==nil && h.videoSurface.superview === c.view && h.installs==(moved ? 1:0),"cancel restores existing surface and settles token")
                n+=1
            }}}}}
            print("PASS: \(n) actual cancelled-exit combinations")
        }
        if group=="geometry" || group=="all" {
            var native=0,root=0
            for running in [false,true] {for displayed in [false,true] {for pending in [false,true] {for rotating in [false,true] {for transition in [false,true] {
                let h=Host(),c=NativeVideoFullscreenController();h.fullscreenController=c;h.running=running;h.displayedVideo=displayed;c.geometryTransitioning=rotating
                if pending || transition {let id=h.fullscreenLifecycle.beginEntry();if pending{_ = h.fullscreenLifecycle.deferStopIfTransitioning()};if !transition{_ = h.fullscreenLifecycle.finishEntry(id)}}
                h.bindGeometry(c);c.geometryTransitionChanged?()
                check(h.videoSurface.isUserInteractionEnabled == (running && displayed && !pending && !rotating && !transition),"native geometry must not reopen input")
                h.fullscreenController=NativeVideoFullscreenController();h.videoSurface.isUserInteractionEnabled=false;c.geometryTransitionChanged?();check(!h.videoSurface.isUserInteractionEnabled,"stale native owner ignored")
                native+=1
            }}}}}
            for running in [false,true] {for displayed in [false,true] {for pending in [false,true] {for registered in [false,true] {
                let h=Host(),c=Coordinator(registered);h.fullscreenContainer=UIView();h.running=running;h.displayedVideo=displayed
                if pending {let id=h.fullscreenLifecycle.beginEntry();_ = h.fullscreenLifecycle.deferStopIfTransitioning();_ = h.fullscreenLifecycle.finishEntry(id)}
                h.rootGeometry(c);if registered{check(!h.videoSurface.isUserInteractionEnabled,"root input paused during geometry");c.done?(0)}
                check(h.videoSurface.isUserInteractionEnabled == (running && displayed && !pending),"root geometry must not reopen input")
                check(h.fullscreenLifecycle.geometryID==nil,"root geometry settled")
                root+=1
            }}}}
            print("PASS: \(native) native geometry and \(root) root geometry combinations")
        }
        if group=="startup" || group=="all" {
            let h=Host();h.displayedVideo=false;h.bindStartup();h.sameDevice.onStage?("stage");let work=h.startupHintTask!
            work.body();check(!h.startupHint.isHidden,"pre-video hint appears")
            h.receiver.onProjectionVideoReady?()
            check(h.sourceVideoReadyForAutomation && h.sameDevice.received==1 && h.networkStartupTask==nil && h.activity=="video","source milestone remains intact")
            check(h.startupHint.isHidden && h.startupHintTask==nil && work.cancelled,"source readiness clears startup hint even without preview")
            let ready=h.statusLabel.text;work.body();h.sameDevice.onStage?("late");h.hint()
            check(h.startupHint.isHidden && h.startupHintTask==nil && h.statusLabel.text==ready,"late stage or hint cannot regress source-ready status")
            check(ready=="已收到 CarPlay 视频，等待本机显示","source ready is distinct from display ready")
            let shown=Host();shown.displayedVideo=true;shown.statusLabel.text="displayed";shown.bindStartup();shown.receiver.onProjectionVideoReady?();check(shown.statusLabel.text=="displayed","already displayed remains displayed")
            let stale=Host();stale.displayedVideo=false;stale.bindStartup();stale.localStartupID=UUID();stale.receiver.onProjectionVideoReady?();check(!stale.sourceVideoReadyForAutomation,"old startup rejected")
            print("PASS: startup source/preview distinction, hint cancellation, stale stage and startup identity")
        }
    }
}
'''
fixture=fixture.replace('// BUTTON_PREFIX',button_prefix).replace('// STARTUP',startup).replace('// STAGE',stage).replace('// NATIVE_GEOMETRY',native_geometry).replace('// ROOT_GEOMETRY',root_geometry).replace('// METHODS',fade+cancel+hint)
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp); (path/'Fixture.swift').write_text(fixture)
    subprocess.run(['swiftc','-parse-as-library','-swift-version','5',str(root/'Modules/DerPlayCore/Sources/DerPlayCore/DerPlayFullscreenLifecycle.swift'),str(path/'Fixture.swift'),'-o',str(path/'test')],check=True)
    groups=sys.argv[2:] or ['all']
    rc=0
    for group in groups: rc=max(rc,subprocess.run([str(path/'test'),group]).returncode)
    sys.exit(rc)
