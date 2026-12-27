import AppKit
import CoreGraphics
import Combine

@main struct DesktopSceneTests {
    @MainActor static func main() throws {
        let visible = CGRect(x: -2560,y: 27,width: 2560,height: 1350)
        let frame = CGRect(x: -2500,y: 1080,width: 400,height: 220)
        let rect = MendDesktopRect.from(frame: frame,visible: visible)
        let restored = rect.frame(in: visible)
        precondition(abs(restored.minX-frame.minX)<0.001 && abs(restored.minY-frame.minY)<0.001)
        precondition(abs(restored.width-frame.width)<0.001 && abs(restored.height-frame.height)<0.001)
        let resizedDisplay = CGRect(x: 0,y: 0,width: 1920,height: 1080)
        let resized = rect.frame(in: resizedDisplay)
        precondition(abs(resized.width/resizedDisplay.width - rect.width) < 0.0001)
        let clamped = MendDesktopRect(x: -.infinity,y: 88,width: 999,height: -2).normalized(snap:true)
        precondition(clamped.x == 0 && clamped.width == 1 && clamped.height >= MendDesktopRect.minimum && clamped.y+clamped.height <= 1.00001)

        var doc = MendDesktopSceneDocument()
        let old = MendDesktopWidget(kind:.clock,rect:rect,appearance:.legacy)
        doc.connect(id:"A",name:"Laptop",size:CGSize(width:1440,height:900),legacy:[old])
        doc.connect(id:"B",name:"Monitor",size:CGSize(width:2560,height:1440))
        var scene = doc.displays["B"]!
        scene.snap = true
        let first = scene.add(.note,at:CGPoint(x:0.25,y:0.25))
        let second = scene.add(.note,at:CGPoint(x:0.7,y:0.7))
        precondition(first != second && scene.widgets.count == 2)
        scene.widgets[0].note = "First"
        scene.widgets[1].note = "Second"
        scene.widgets[0].appearance.surface = .transparent
        scene.widgets[0].references = [.init(path:"/tmp/test.pdf"),.init(path:"/tmp/test.pdf"),.init(path:"relative")]
        scene.normalize()
        precondition(scene.widgets[0].references.count == 1)
        scene.stack(first,with:second)
        precondition(scene.visibleWidgets.count == 1 && scene.visibleWidgets[0].id == first)
        scene.selectStack(first)
        precondition(scene.visibleWidgets[0].id == second)
        scene.setRect(second,.init(x:0.4,y:0.5,width:0.2,height:0.22))
        precondition(scene.widgets[0].rect == scene.widgets[1].rect)
        scene.unstack(first)
        precondition(scene.visibleWidgets.count == 2 && scene.widgets.allSatisfy{ $0.stackID == nil })
        scene.stack(first,with:second)
        scene.remove(first)
        precondition(scene.visibleWidgets.count == 1 && scene.widgets[0].stackID == nil)
        doc.displays["B"] = scene
        let savedLayout = scene.widgets
        doc.connect(id:"A",name:"Laptop reconnected",size:CGSize(width:1920,height:1080))
        precondition(doc.displays["B"]?.widgets == savedLayout)
        doc.connect(id:"B",name:"Monitor reconnected",size:CGSize(width:1920,height:1080))
        precondition(doc.displays["B"]?.widgets == savedLayout)
        var launchScene = MendDesktopDisplayScene(name:"Launch",width:1440,height:900)
        let launcherA = launchScene.add(.quickLaunch,at:CGPoint(x:0.2,y:0.2))
        let launcherB = launchScene.add(.quickLaunch,at:CGPoint(x:0.8,y:0.8))
        let pinned = launchScene.add(.pinnedItems,at:CGPoint(x:0.5,y:0.5))
        launchScene.widgets[0].references = [.init(path:"/Applications/Safari.app")]
        launchScene.widgets[1].references = [.init(path:"/tmp/document.pdf")]
        launchScene.widgets[2].references = [.init(path:"/tmp/folder")]
        launchScene.normalize()
        precondition(launcherA != launcherB && launchScene.widgets.count == 3 && launchScene.widgets.allSatisfy{ $0.kind == .quickLaunch })
        precondition(launchScene.widgets.map(\.id) == [launcherA,launcherB,pinned] && launchScene.widgets[2].references.first?.path == "/tmp/folder")
        precondition(!MendDesktopWidgetKind.availableKinds.contains(.pinnedItems))
        var styling = MendDesktopDisplayScene(name: "Styles", width: 1440, height: 900)
        let firstStyle = styling.add(.clock, at: CGPoint(x: 0.3, y: 0.3))
        let secondStyle = styling.add(.note, at: CGPoint(x: 0.7, y: 0.6))
        let firstRect = styling.widgets[0].rect
        styling.widgets[0].positionLocked = true
        styling.setRect(firstStyle, .init(x: 0.5, y: 0.5, width: 0.3, height: 0.3))
        precondition(styling.widgets[0].rect == firstRect)
        styling.stack(firstStyle, with: secondStyle)
        precondition(styling.visibleWidgets.count == 2)
        styling.widgets[0].positionLocked = false
        styling.stack(firstStyle, with: secondStyle)
        precondition(styling.visibleWidgets.count == 1)
        styling.widgets[1].positionLocked = true
        let stackRect = styling.widgets[0].rect
        styling.setRect(firstStyle, .init(x: 0.1, y: 0.1, width: 0.4, height: 0.4))
        precondition(styling.widgets.allSatisfy { $0.rect == stackRect })
        styling.widgets[1].positionLocked = false
        styling.unstack(firstStyle)
        precondition(styling.visibleWidgets.count == 2)
        var newStyle = MendDesktopAppearance.legacy
        newStyle.font = .monospaced
        styling.useAppearance(newStyle, applyToExisting: false)
        _ = styling.add(.timer, at: CGPoint(x: 0.5, y: 0.5))
        precondition(styling.widgets[2].appearance == newStyle && styling.widgets[0].appearance != newStyle)
        styling.useAppearance(newStyle, applyToExisting: true)
        precondition(styling.widgets.allSatisfy { $0.appearance == newStyle })
        let stylesRoundtrip = try JSONDecoder().decode(MendDesktopDisplayScene.self, from: JSONEncoder().encode(styling))
        precondition(stylesRoundtrip == styling)
        var legacyStyles = try JSONSerialization.jsonObject(with: JSONEncoder().encode(styling)) as! [String: Any]
        legacyStyles.removeValue(forKey: "defaultAppearance")
        if var oldWidgets = legacyStyles["widgets"] as? [[String: Any]] {
            for index in oldWidgets.indices { oldWidgets[index].removeValue(forKey: "positionLocked") }
            legacyStyles["widgets"] = oldWidgets
        }
        let decodedLegacyStyle = try JSONDecoder().decode(MendDesktopDisplayScene.self, from: JSONSerialization.data(withJSONObject: legacyStyles))
        precondition(decodedLegacyStyle.defaultAppearance == nil && decodedLegacyStyle.widgets.allSatisfy { !$0.isPositionLocked })
        // Mirroring shares a normalized model, not an NSWindow or duplicated
        // per-display stored settings. Independent layouts are never overwritten.
        var mirrored = MendDesktopSceneDocument()
        mirrored.connect(id: "A", name: "Laptop", size: CGSize(width: 1440, height: 900))
        mirrored.connect(id: "B", name: "External", size: CGSize(width: 2560, height: 1440))
        var localA = mirrored.displays["A"]!
        let sharedID = localA.add(.note, at: CGPoint(x: 0.3, y: 0.4))
        localA.widgets[0].note = "Laptop independently"
        var localB = mirrored.displays["B"]!
        let localBID = localB.add(.clock, at: CGPoint(x: 0.8, y: 0.2))
        mirrored.displays["A"] = localA; mirrored.displays["B"] = localB
        mirrored.setMirrorsWidgets(true, sourceID: "A")
        precondition(mirrored.mirrorsWidgets && mirrored.scene(for: "B")?.widgets.first?.id == sharedID)
        precondition(mirrored.scene(for: "A")?.widgets == mirrored.scene(for: "B")?.widgets)
        precondition(mirrored.scene(for: "B")?.width == 2560 && mirrored.scene(for: "A")?.width == 1440)
        let widgetKeys = Set(["A", "B"].map { MendDesktopPanelKey(displayID: $0, widgetID: sharedID) })
        precondition(widgetKeys.count == 2)
        var mirroredEdit = mirrored.scene(for: "B")!
        mirroredEdit.widgets[0].note = "Shared edit on external"
        mirroredEdit.setRect(sharedID, .init(x: 0.4, y: 0.34, width: 0.3, height: 0.3))
        mirrored.updateScene(mirroredEdit, for: "B")
        precondition(mirrored.scene(for: "A")?.widgets.first?.note == "Shared edit on external")
        precondition(mirrored.scene(for: "A")?.widgets.first?.rect == mirrored.scene(for: "B")?.widgets.first?.rect)
        precondition(mirrored.displays["A"] == localA && mirrored.displays["B"] == localB)
        mirrored.connect(id: "C", name: "New external", size: CGSize(width: 1920, height: 1080))
        precondition(mirrored.scene(for: "C")?.widgets.first?.id == sharedID && mirrored.displays["C"]?.widgets.isEmpty == true)
        let synced = try JSONDecoder().decode(MendDesktopSceneDocument.self, from: JSONEncoder().encode(mirrored))
        precondition(synced == mirrored)
        mirrored.setMirrorsWidgets(false, sourceID: "B")
        precondition(mirrored.scene(for: "A") == localA && mirrored.scene(for: "B") == localB)
        precondition(mirrored.scene(for: "C")?.widgets.isEmpty == true)
        mirrored.setMirrorsWidgets(true, sourceID: "B")
        precondition(mirrored.scene(for: "B")?.widgets.first?.note == "Shared edit on external")
        mirrored.reseedSharedLayout(from: "B")
        precondition(mirrored.scene(for: "A")?.widgets.first?.id == localBID && mirrored.displays["A"] == localA)
        let decoded = try JSONDecoder().decode(MendDesktopSceneDocument.self,from:JSONEncoder().encode(doc))
        precondition(decoded == doc)

        var timer = MendDesktopTimerState()
        let now = Date()
        timer.setMinutes(5)
        timer.adjustMinutes(by: 1, at: now); precondition(timer.minutes == 6 && timer.remaining(at:now) == 360)
        timer.adjustMinutes(by: -1, at: now); precondition(timer.minutes == 5 && timer.remaining(at:now) == 300)
        timer.adjustMinutes(by: -180, at: now); precondition(timer.minutes == 1)
        timer.adjustMinutes(by: 180, at: now); precondition(timer.minutes == 180)
        timer.setMinutes(5); timer.start(at:now)
        timer.adjustMinutes(by: 1, at: now); precondition(timer.minutes == 5 && timer.deadline != nil)
        precondition(timer.remaining(at:now.addingTimeInterval(62)) == 238)
        timer.pause(at:now.addingTimeInterval(62))
        precondition(timer.remaining(at:now.addingTimeInterval(120)) == 238)
        timer.start(at:now.addingTimeInterval(120))
        precondition(timer.remaining(at:now.addingTimeInterval(500)) == 0 && !timer.isRunning(at:now.addingTimeInterval(500)))
        timer.setBreak(true); precondition(timer.minutes == 5 && timer.breakPhase)
        timer.setBreak(false); precondition(timer.minutes == 25 && !timer.breakPhase)

        // Life is entirely opt-in and backward compatible with scene
        // objects created before the optional life field existed.
        var oldObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String:Any]
        oldObject.removeValue(forKey: "life")
        oldObject.removeValue(forKey: "clockStyle")
        let oldDecoded = try JSONDecoder().decode(MendDesktopWidget.self, from: JSONSerialization.data(withJSONObject:oldObject))
        precondition(oldDecoded == old && oldDecoded.life == nil && oldDecoded.effectiveClockStyle == .digital)
        var analog = old; analog.clockStyle = .analog
        let decodedAnalog = try JSONDecoder().decode(MendDesktopWidget.self, from: JSONEncoder().encode(analog))
        precondition(decodedAnalog.effectiveClockStyle == .analog && old.effectiveClockStyle == .digital)
        let cal = MendDesktopLifeDate.calendar(timeZone: TimeZone(secondsFromGMT:0)!)
        func day(_ year:Int,_ month:Int,_ day:Int) -> Date {
            MendDesktopLifeDate(year:year,month:month,day:day).date(in:cal)!
        }
        var life = MendDesktopLifeOptions()
        precondition(MendDesktopLifeProgress.calculate(life,now:day(2020,2,29),calendar:cal) == nil)
        life.birthday = MendDesktopLifeDate(year:2000,month:2,day:29)
        life.targetYears = 80
        for unit in MendDesktopLifeUnit.allCases {
            life.unit = unit
            let progress = MendDesktopLifeProgress.calculate(life,now:day(2020,2,29),calendar:cal)!
            precondition(progress.totalDays == 29220 && progress.elapsedDays == 7305)
            precondition(abs(progress.percentElapsed-25) < 0.0001)
            precondition(progress.cellCount <= MendDesktopLifeProgress.maximumCells && progress.cellCount > 0)
            precondition(progress.unitsPerCell * progress.cellCount >= progress.totalUnits)
            precondition(progress.remainingUnits + Int(floor(progress.elapsedBucketProgress + 1e-8)) == progress.totalUnits)
            let capacity = progress.cellCount*progress.unitsPerCell - progress.totalUnits
            precondition(capacity >= 0 && capacity < progress.unitsPerCell)
            for cell in 0..<progress.cellCount { precondition((0...1).contains(progress.fillFraction(at:cell))) }
            if unit == .years { precondition(progress.totalUnits == 80 && progress.remainingUnits == 60 && progress.unitsPerCell == 1) }
            if unit == .months { precondition(progress.totalUnits == 960 && progress.remainingUnits == 720) }
            if unit == .days { precondition(progress.totalUnits == 29220 && progress.remainingUnits == 21915) }
            let atTarget = MendDesktopLifeProgress.calculate(life,now:day(2080,2,29),calendar:cal)!
            precondition(atTarget.percentElapsed == 100 && atTarget.remainingUnits == 0 && atTarget.targetReached)
            precondition((0..<atTarget.cellCount).allSatisfy{ atTarget.fillFraction(at:$0) == 1 })
            let afterTarget = MendDesktopLifeProgress.calculate(life,now:day(2081,1,1),calendar:cal)!
            precondition(afterTarget.percentElapsed == 100 && afterTarget.remainingUnits == 0)
        }
        life.targetYears = 1; life.birthday = MendDesktopLifeDate(year:2020,month:2,day:29); life.unit = .years
        let leapAnniversary = MendDesktopLifeProgress.calculate(life,now:day(2021,2,28),calendar:cal)!
        precondition(leapAnniversary.percentElapsed == 100 && leapAnniversary.remainingUnits == 0 && leapAnniversary.totalDays == 365)
        life.unit = .months; life.birthday = MendDesktopLifeDate(year:2023,month:1,day:31)
        let endOfFebruary = MendDesktopLifeProgress.calculate(life,now:day(2023,2,28),calendar:cal)!
        precondition(abs(endOfFebruary.elapsedBucketProgress-1)<0.0001 && endOfFebruary.remainingUnits == 11)
        life.unit = .weeks
        let partialWeek = MendDesktopLifeProgress.calculate(life,now:day(2023,2,1),calendar:cal)!
        precondition(partialWeek.totalUnits == 53 && abs(partialWeek.elapsedBucketProgress-1.0/7)<0.0001)
        precondition(partialWeek.fillFraction(at:partialWeek.cellCount) == 0)
        life.birthday = MendDesktopLifeDate(year:2024,month:2,day:30)
        precondition(MendDesktopLifeProgress.calculate(life,now:day(2025,1,1),calendar:cal) == nil)
        life.birthday = MendDesktopLifeDate(year:2025,month:1,day:2)
        precondition(MendDesktopLifeProgress.calculate(life,now:day(2025,1,1),calendar:cal) == nil)
        let nyCalendar = MendDesktopLifeDate.calendar(timeZone: TimeZone(identifier:"America/New_York")!)
        let spring = MendDesktopLifeDate(year:2025,month:3,day:9).date(in:nyCalendar)!
        let nextSpring = MendDesktopLifeProgress.nextDay(after:spring,calendar:nyCalendar)
        precondition(nextSpring.timeIntervalSince(spring) == 23*3600)
        let fall = MendDesktopLifeDate(year:2025,month:11,day:2).date(in:nyCalendar)!
        precondition(MendDesktopLifeProgress.nextDay(after:fall,calendar:nyCalendar).timeIntervalSince(fall) == 25*3600)
        let civil = MendDesktopLifeDate(year:2000,month:2,day:29)
        precondition(MendDesktopLifeDate(civil.date(in:nyCalendar)!,calendar:nyCalendar) == civil)
        life.birthday = civil; life.targetYears = 90; life.unit = .days; life.mode = .countdown
        var lifeScene = MendDesktopDisplayScene(name:"Life",width:1440,height:900)
        let lifeID = lifeScene.add(.life,at:CGPoint(x:0.5,y:0.5))
        precondition(lifeScene.widgets.first?.life?.birthday == nil)
        lifeScene.widgets[0].life = life
        let lifeRoundtrip = try JSONDecoder().decode(MendDesktopDisplayScene.self,from:JSONEncoder().encode(lifeScene))
        precondition(lifeRoundtrip.widgets[0].id == lifeID && lifeRoundtrip.widgets[0].life == life)

        let suite = "MendDesktopSceneTest-\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let store = MendDesktopSceneStore(defaults:prefs)
        let display = MendDesktopDisplayInfo(id:"test",name:"Test",visible:visible)
        store.connect([display],legacy:[old])
        precondition(store.hasSavedDocument && store.document.displays["test"]?.widgets.count == 1)
        let added = store.add(.photoFrame,to:"test")!
        store.updateWidget(added,in:"test") { $0.references = [.init(path:"/tmp/photo.png")] }
        let reloaded = MendDesktopSceneStore(defaults:prefs)
        precondition(reloaded.widget(added,in:"test")?.references[0].path == "/tmp/photo.png")
        store.connect([],legacy:[])
        precondition(store.document.displays["test"]?.widgets.count == 2)
        // A live widget receives only its own meaningful value changes.
        // Mirrored panels have independent hosts but the same persisted model.
        let keyA = MendDesktopPanelKey(displayID: "test", widgetID: old.id)
        let keyB = MendDesktopPanelKey(displayID: "test", widgetID: added)
        let projectionA = store.presentation(for: keyA)
        let projectionB = store.presentation(for: keyB)
        precondition(store.presentationCount == 2 && store.presentation(for: keyA) === projectionA)
        var aUpdates = 0, bUpdates = 0
        let observationA = projectionA.$widget.dropFirst().sink { _ in aUpdates += 1 }
        let observationB = projectionB.$widget.dropFirst().sink { _ in bUpdates += 1 }
        store.updateWidget(added, in: "test") { $0.label = "Photo" }
        precondition(aUpdates == 0 && bUpdates == 1)
        store.updateWidget(added, in: "test") { $0.label = "Photo" }
        precondition(aUpdates == 0 && bUpdates == 1)
        store.updateWidget(old.id, in: "test") { $0.label = "Clock" }
        precondition(aUpdates == 1 && bUpdates == 1)
        let externalDisplay = MendDesktopDisplayInfo(id: "external", name: "External", visible: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        store.connect([display, externalDisplay])
        store.setMirrorsWidgets(true, sourceID: "test")
        let mirroredKey = MendDesktopPanelKey(displayID: "external", widgetID: old.id)
        let mirrorProjection = store.presentation(for: mirroredKey)
        var mirroredUpdates = 0
        let mirrorObservation = mirrorProjection.$widget.dropFirst().sink { _ in mirroredUpdates += 1 }
        store.updateWidget(old.id, in: "external") { $0.label = "Shared clock" }
        precondition(aUpdates == 2 && bUpdates == 1 && mirroredUpdates == 1)
        precondition(projectionA.widget?.label == "Shared clock" && mirrorProjection.widget?.label == "Shared clock")
        store.mutate("test") { $0.stack(added, with: old.id) }
        precondition(projectionA.widget == nil && mirrorProjection.widget == nil && projectionB.widget != nil)
        store.retirePresentation(for: mirroredKey)
        precondition(store.presentationCount == 2)
        observationA.cancel(); observationB.cancel(); mirrorObservation.cancel()
        store.setMirrorsWidgets(false, sourceID: "test")
        precondition(store.widget(old.id, in: "test")?.label == "Clock" && store.scene(for:"external")?.widgets.isEmpty == true)
        store.retirePresentation(for: keyA); store.retirePresentation(for: keyB)
        precondition(store.presentationCount == 0)

        // Demand remains empty for decorative clocks and grows only for
        // relevant visible providers; rounded metrics suppress redundant UI.
        let none = MendDesktopWidgetDemand()
        let decorative = MendDesktopWidgetDemand(kinds: [.clock, .note])
        precondition(!decorative.needsActivationObserver && !decorative.storage && !decorative.agenda)
        let relevant = MendDesktopWidgetDemand(kinds: [.calendar, .systemGlance, .timer, .storage])
        precondition(relevant.agenda && relevant.storage && relevant.needsActivationObserver)
        precondition(relevant.changed(.timer, from: none) && !relevant.changed(.batteries, from: none))
        precondition(MendDesktopWidgetDemand(lateralStorage: true).storage)
        precondition(MendDesktopGlanceReading(cpu: 10.1, ram: 50.1, gpu: nil) ==
                     MendDesktopGlanceReading(cpu: 10.4, ram: 49.8, gpu: nil))
        precondition(MendDesktopGlanceReading(cpu: .nan, ram: .infinity, gpu: -1).gpu == 0)
        let scheduleNow = Date(timeIntervalSinceReferenceDate: 1000)
        precondition(MendDesktopRefreshSchedule.nextAgendaDelay(now: scheduleNow, lastRefresh: scheduleNow, nextEnd: nil) == 300)
        precondition(MendDesktopRefreshSchedule.nextAgendaDelay(now: scheduleNow, lastRefresh: scheduleNow, nextEnd: scheduleNow.addingTimeInterval(25)) == 25)
        precondition(MendDesktopRefreshSchedule.nextAgendaDelay(now: scheduleNow, lastRefresh: scheduleNow.addingTimeInterval(-65), nextEnd: nil) == 235)
        precondition(MendDesktopRefreshSchedule.nextAgendaDelay(now: scheduleNow, lastRefresh: scheduleNow, nextEnd: scheduleNow.addingTimeInterval(-1)) == 1)

        let corrupt = Data("invalid-document".utf8)
        prefs.set(corrupt,forKey:MendDesktopSceneStore.key)
        // No dirty scene: shutdown/flush does not rewrite persisted data.
        store.flush()
        precondition(prefs.data(forKey: MendDesktopSceneStore.key) == corrupt)
        let recovery = MendDesktopSceneStore(defaults:prefs)
        precondition(recovery.recoveryRequired)
        recovery.connect([display],legacy:[old])
        recovery.flush()
        precondition(prefs.data(forKey:MendDesktopSceneStore.key) == corrupt)
        print("Desktop scene tests passed: projections, mirrored and hidden widgets, demand gating, metric deduplication, agenda deadlines, clean flush, geometry, persistence, Life accounting, DST, legacy decode")
    }
}
