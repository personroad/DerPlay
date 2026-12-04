import Foundation
@main struct Smoke {
    static func main() throws {
        typealias S = CarPlayGeometrySession
        typealias G = CarPlayDisplayGeometry
        typealias E = CarPlayGeometryEditor
        typealias R = G.Rect
        var count = 0
        func check(_ condition: @autoclosure () -> Bool) {
            count += 1; precondition(condition(), "assertion \(count)")
        }
        let display = R(x:0,y:0,width:1200,height:600)
        let safe = R(x:90,y:6,width:1020,height:552)
        let observed = G.Geometry(display:.init(region:display,origin:.measured))
        let baseline = S.Definition()
        func snapshot(_ d:S.Definition, mode:String = "local", observed g:G.Geometry = observed) -> S.Snapshot {
            .init(mode:mode,observed:g,definition:.defined(d),rasterWidth:1200,rasterHeight:600)
        }
        check(snapshot(baseline).localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:132) == nil)
        check((try? E.replaceLocalBatterySplit(baseline,interaction:.details)) == nil)
        // Decode a legacy configuration with no new field, preserving disabled state.
        let raw = try JSONEncoder().encode(baseline)
        let legacy = try JSONDecoder().decode(S.Definition.self,from:raw)
        check(legacy.localBatterySplit == nil && legacy == baseline)
        let suite = "DerPlay.R407.\(UUID())"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let store = S.Store(defaults:defaults)
        for layout in [G.Layout.localLeft,.localRight,.localTop,.localBottom] {
            let base = try E.replaceLocal(baseline,display:"",layout:layout.rawValue,localPixels:"180")
            check(snapshot(base).localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:132) == nil)
            for interaction in [S.BatterySplitInteraction.details,.readOnly] {
                let d = try E.replaceLocalBatterySplit(base,interaction:interaction)
                check(d.protocolPolicy == baseline.protocolPolicy && d.panes == nil)
                let snap = snapshot(d)
                check(CarPlayGeometryWire.decide(snap,width:1200,height:600,dynamic:false) == CarPlayGeometryWire.decide(snapshot(base),width:1200,height:600,dynamic:false))
                let plan = snap.localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:132)!
                let main = plan.backToFront[0].region, bms = plan.backToFront[1].region
                check(safe.contains(main) && safe.contains(bms))
                check(main.width*main.height+bms.width*bms.height == safe.width*safe.height)
                check((layout == .localLeft || layout == .localRight) ? bms.width == 180 : bms.height == 180)
                switch layout {
                case .localLeft: check(bms.x == safe.x && main.x == safe.x+180)
                case .localRight: check(main.x == safe.x && bms.x == safe.x+safe.width-180)
                case .localTop: check(bms.y == safe.y && main.y == safe.y+180)
                case .localBottom: check(main.y == safe.y && bms.y == safe.y+safe.height-180)
                case .full: preconditionFailure()
                }
                check(S.liveCardSurfacePlan(plan,actualDisplay:display) == .init(main:main,battery:bms))
                let mapping = S.LiveTouchMapping(plan:plan)!
                check(mapping.plan == plan)
                let point = mapping.pixel(point:CGPoint(x:150,y:90),videoSize:CGSize(width:1200,height:600),bounds:CGRect(x:0,y:0,width:300,height:180),clamp:false)!
                var router = S.TouchRouter(plan:plan)
                check(router.begin(id:1,x:point.0,y:point.1)?.content == .carPlayMain)
                let detail = router.begin(id:2,x:bms.x,y:bms.y)
                if interaction == .details { check(detail?.content == .batteryBMS) } else { check(detail == nil) }
                check(router.move(id:1,x:bms.x,y:bms.y)?.content == .carPlayMain)
                let cancelled = router.replacePlan(nil)
                check(cancelled.count == (interaction == .details ? 2 : 1))
                check(router.activeCount == 0)
                check(plan.hit(x:0,y:0) == .none)
                check(snap.localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:181) == nil)
                check(snap.localBatteryLayerPlan(actualDisplay:display,usable:.init(x:0,y:0,width:1201,height:600),minimumPixels:132) == nil)
                check(snap.localBatteryLayerPlan(actualDisplay:.init(x:0,y:0,width:1300,height:600),usable:safe,minimumPixels:132) == nil)
                check(snapshot(d,observed:.init()).localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:132) == nil)
                check(store.save(d,mode:"local")); check(store.read("local") == .defined(d)); check(store.read("browser") == .absent)
                let disabled = try E.replaceLocalBatterySplit(d,interaction:nil)
                check(disabled.layout == d.layout && disabled.localPixels == d.localPixels)
                check(snapshot(disabled).localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:132) == nil)
                let full = try E.replaceLocal(d,display:"",layout:"full",localPixels:"0")
                check(full.localBatterySplit == nil && full.valid)
                var conflict = d
                conflict.panes = .init(items:[.init(content:.batteryBMS,source:.vehicle,renderer:.receiver,role:.instrument,region:bms,layer:.init(z:1,touch:.receive))])
                check(!conflict.valid && !store.save(conflict,mode:"local"))
                check(store.read("local") == .defined(d))
                // Different mode settings cannot overwrite the local mode.
                check(store.save(base,mode:"browser")); check(store.read("local") == .defined(d)); check(store.reset("browser"))
                // Even directly supplied unsafe/misordered plans fail closed.
                var overlap = plan.backToFront
                overlap[1] = .init(content:.batteryBMS,region:main,layer:.init(z:1,touch:.receive))
                check(S.liveCardSurfacePlan(.init(display:display,backToFront:overlap),actualDisplay:display) == nil)
                check(S.LiveTouchMapping(plan:.init(display:display,backToFront:overlap)) == nil)
                var block = plan.backToFront
                block[1] = .init(content:.batteryBMS,region:bms,layer:.init(z:1,touch:.block))
                check(S.liveCardSurfacePlan(.init(display:display,backToFront:block),actualDisplay:display) == nil)
                var card = plan.backToFront
                card.append(.init(content:.music,region:bms,layer:.init(z:2,touch:.passthrough)))
                check((S.liveCardSurfacePlan(.init(display:display,backToFront:card),actualDisplay:display) != nil) == (interaction == .readOnly))
            }
        }
        // Three independent regions: preserve the original wire negotiation and touch ownership.
        for layout in [G.Layout.localLeft, .localRight, .localTop, .localBottom] {
            let base = try E.replaceLocal(baseline,display:"",layout:layout.rawValue,localPixels:"180")
            for interaction in [S.BatterySplitInteraction.readOnlyWithStatus, .detailsWithStatus] {
                let d = try E.replaceLocalBatterySplit(base,interaction:interaction)
                let snap = snapshot(d)
                let plan = snap.localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:132)!
                check(plan.backToFront.count == 3)
                let main = plan.backToFront[0].region, battery = plan.backToFront[1].region, status = plan.backToFront[2].region
                check(plan.backToFront[2].content == .warning && plan.backToFront[2].layer.touch == .passthrough)
                check([main,battery,status].allSatisfy { safe.contains($0) })
                check(main.width*main.height+battery.width*battery.height+status.width*status.height == safe.width*safe.height)
                check(S.liveCardSurfacePlan(plan,actualDisplay:display) != nil)
                check(plan.hit(x:status.x,y:status.y) == .none)
                var router = S.TouchRouter(plan:plan)
                check(router.begin(id:1,x:status.x,y:status.y) == nil)
                check((router.begin(id:2,x:battery.x,y:battery.y)?.content == .batteryBMS) == (interaction == .detailsWithStatus))
                check(router.begin(id:3,x:main.x,y:main.y)?.content == .carPlayMain)
                check(CarPlayGeometryWire.decide(snap,width:1200,height:600,dynamic:false) == CarPlayGeometryWire.decide(snapshot(base),width:1200,height:600,dynamic:false))
                check(store.save(d,mode:"local") && store.read("local") == .defined(d))
                var invalid = plan.backToFront
                invalid[2] = .init(content:.warning,region:main,layer:.init(z:2,touch:.passthrough))
                check(S.liveCardSurfacePlan(.init(display:display,backToFront:invalid),actualDisplay:display) == nil)
                check(snap.localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:181) == nil)
            }
        }
        var restricted = try E.replaceLocal(baseline,display:"",layout:"localRight",localPixels:"180")
        restricted = try E.replaceLocalBatterySplit(restricted,interaction:.details)
        restricted.localPolicy.viewArea = .init(x:100,y:20,width:1000,height:530)
        restricted.localPolicy.safeArea = .init(x:120,y:30,width:960,height:500)
        let plan = snapshot(restricted).localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:132)!
        check(restricted.localPolicy.safeArea!.contains(plan.backToFront[0].region))
        check(restricted.localPolicy.safeArea!.contains(plan.backToFront[1].region))
        restricted.localPolicy.display = .init(x:0,y:0,width:1300,height:600)
        check(snapshot(restricted).localBatteryLayerPlan(actualDisplay:display,usable:safe,minimumPixels:132) == nil)
        check(S.batterySplitPlan(display:display,usable:safe,layout:.full,localPixels:0,interaction:.details,minimumPixels:132) == nil)
        check(S.batterySplitPlan(display:display,usable:safe,layout:.localRight,localPixels:1020,interaction:.details,minimumPixels:132) == nil)
        check(S.batterySplitPlan(display:display,usable:safe,layout:.localRight,localPixels:900,interaction:.details,minimumPixels:132) == nil)
        // Exercise local display using a real decoded-value structure; test fixture only.
        let reading = ANTBMSReading(voltage:52.34,current:-12.5,power:-654,stateOfCharge:73,stateOfHealth:99,stateCode:3,capacityAh:100,remainingAh:73,cells:[3.1,3.13],temperatures:[25,nil],mosTemperature:26,protectionBits:1,warningBits:0)
        let config = ANTBMSCardConfiguration(savedFields:["voltage","charge"])
        let compact = config.lines(for:reading)
        let rows = config.localRows(for:reading,details:false)
        check(rows.count == 3 && rows[0].contains("告警"))
        check(rows[1] == "总压  52.34V" && rows[2] == "电量  73%")
        let details = config.localRows(for:reading,details:true)
        check(details.count == 7 && details.contains("电流  -12.5A") && details.contains("功率  -654W"))
        check(config.lines(for:reading) == compact)
        check(config.fields == [.voltage,.charge])
        check(ANTBMSStatusPanel(reading:nil).state == .unavailable)
        check(ANTBMSStatusPanel(reading:reading).state == .reportedAlarm)
        check(ANTBMSStatusPanel(reading:reading).lines.contains("保护 0x1"))
        print("PASS \(count) assertions")
    }
}
