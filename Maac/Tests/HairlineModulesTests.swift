import Foundation

@main
struct HairlineModulesTests {
    static func main() throws {
        let suite = "Mend.synthetic.hairline.modules.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(42, forKey: "hairline.displayID")
        defaults.set(["fake"], forKey: "hairline.selectedCalendars")
        var prefs = HairlineLayoutPreferences.load(from: defaults)
        precondition(prefs.visibleModules == [.clock, .agenda, .media] && !prefs.hasClockIndicator && !prefs.hasTimerIndicator)
        prefs.set(.timer, enabled: true); prefs.set(.weather, enabled: true)
        prefs.move(.timer, by: -1)
        prefs.density = .compact; prefs.surface = .solid; prefs.indicatorTimer = true
        prefs.glassTintStrength = 0.21
        prefs.save(to: defaults)
        precondition(HairlineLayoutPreferences.load(from: defaults) == prefs)
        precondition(defaults.integer(forKey: "hairline.displayID") == 42 && defaults.stringArray(forKey: "hairline.selectedCalendars") == ["fake"])
        let legacy = Data(#"{"order":["media","clock","media"],"enabled":["media","clock"]}"#.utf8)
        let migrated = try JSONDecoder().decode(HairlineLayoutPreferences.self, from: legacy)
        precondition(migrated.visibleModules == [.media, .clock] && Set(migrated.order).count == HairlineModule.available.count)
        precondition(!migrated.indicatorTimer && migrated.surface == .glass && migrated.clampedGlassTint == 0.04)
        let invalidTint = Data(#"{"glassTintStrength":2.0}"#.utf8)
        precondition(try! JSONDecoder().decode(HairlineLayoutPreferences.self, from: invalidTint).clampedGlassTint == 0.45)
        precondition(migrated.clampedGlassOpacity == 0.90)
        var indicator = HairlineLayoutPreferences(); indicator.enabled = []
        indicator.setIndicator(.clock, time: true); indicator.setIndicator(.clock, date: true)
        indicator.setIndicator(.timer, timer: true)
        precondition(indicator.hasClockIndicator && indicator.hasTimerIndicator)
        indicator.setIndicator(.clock, time: false, date: false)
        precondition(!indicator.hasClockIndicator && indicator.enabled.contains(.clock))
        indicator.glassOpacity = 0.71; indicator.save(to: defaults)
        precondition(HairlineLayoutPreferences.load(from: defaults).clampedGlassOpacity == 0.71)
        indicator.restoreGlassAppearance(); precondition(indicator.clampedGlassOpacity == 0.90 && indicator.clampedGlassTint == 0.04)
        let oldTint = Data(#"{"glassTintStrength":0.72}"#.utf8)
        precondition(try! JSONDecoder().decode(HairlineLayoutPreferences.self, from: oldTint).clampedGlassTint == 0.04)
        let clearTint = Data(#"{"glassTintStrength":0}"#.utf8)
        precondition(try! JSONDecoder().decode(HairlineLayoutPreferences.self, from: clearTint).clampedGlassTint == 0)
        for size in [(1440.0,900.0),(2560,1440),(1920,1080),(768,1024),(320,240)] {
            let content = HairlineContentState(calendarCount: 2, reminderCount: 3, mediaReady: true, shelfCount: 1)
            let plan = HairlineLayoutPlan(preferences: prefs, displayWidth: size.0, displayHeight: size.1, content: content)
            precondition(plan.width <= size.0 && plan.height <= size.1)
            precondition(plan.rows.flatMap(\.modules) == prefs.visibleModules.filter { !$0.isHeaderOrFooter })
            precondition(plan.rows.allSatisfy { (1...2).contains($0.modules.count) && $0.height > 0 })
            if plan.width >= 520 { precondition(plan.rows.contains { $0.modules == [.agenda, .media] }) }
            else { precondition(plan.rows.allSatisfy { !$0.isPaired }) }
        }
        var all = HairlineLayoutPreferences()
        all.enabled = Set(HairlineModule.available)
        all.indicatorDate = true; all.indicatorTimer = true
        let opened = HairlineModuleActivity(preferences: all, open: true, tab: .home)
        precondition(opened.calendar && opened.reminders && opened.media && opened.weather && opened.glance && opened.shelf && opened.clock && opened.timer == .expanded)
        let hidden = HairlineModuleActivity(preferences: all, open: false, tab: .home)
        precondition(!hidden.calendar && !hidden.reminders && !hidden.media && !hidden.weather && !hidden.glance && !hidden.shelf && hidden.clock && hidden.timer == .compact)
        all.indicatorDate = false; all.indicatorTimer = false; all.enabled = [.timer]
        let focus = HairlineModuleActivity(preferences: all, open: true, tab: .home)
        precondition(focus.timer == .expanded && !focus.calendar && !focus.media && !focus.clock)
        precondition(HairlineModuleActivity(preferences: all, open: false, tab: .home).timer == .hidden)
        let shelf = HairlineModuleActivity(preferences: all, open: true, tab: .shelf)
        precondition(shelf.shelf && shelf.timer == .hidden)
        precondition(HairlineTimerState.parseMinutes(" 37 ") == 37)
        precondition(HairlineTimerState.parseMinutes("180") == 180)
        for invalid in ["", "0", "181", "-1", "3.5", "25m", "999999999999999999999999"] {
            precondition(HairlineTimerState.parseMinutes(invalid) == nil)
        }
        var timer = HairlineTimerState()
        let now = Date(timeIntervalSinceReferenceDate: 1000)
        timer.setMinutes(1)
        timer.start(at: now)
        precondition(timer.running && timer.remaining(at: now) == 60)
        precondition(timer.nextWake(at: now, presentation: .hidden) == now.addingTimeInterval(60))
        precondition(timer.nextWake(at: now, presentation: .expanded) == now.addingTimeInterval(1))
        precondition(timer.nextWake(at: now, presentation: .compact) == now.addingTimeInterval(1))
        precondition(timer.compactLabel(at: now) == "1m")
        precondition(timer.compactLabel(at: now.addingTimeInterval(1)) == "59s")
        timer.pause(at: now.addingTimeInterval(17.5))
        precondition(!timer.running && timer.remaining(at: now) == 43 && timer.nextWake(at: now, presentation: .hidden) == nil)
        timer.start(at: now.addingTimeInterval(80))
        precondition(timer.remaining(at: now.addingTimeInterval(80)) == 43)
        precondition(timer.reconcile(at: now.addingTimeInterval(125)) && timer.finished && timer.remaining(at: now) == 0)
        precondition(!timer.reconcile(at: now.addingTimeInterval(130)), "completion once")
        precondition(timer.compactLabel(at: now.addingTimeInterval(130)) == "Done")
        precondition(timer.nextWake(at: now.addingTimeInterval(130), presentation: .compact) == now.addingTimeInterval(152.5))
        precondition(timer.compactLabel(at: now.addingTimeInterval(153)) == "")
        precondition(timer.nextWake(at: now.addingTimeInterval(153), presentation: .compact) == nil)
        precondition(timer.nextWake(at: now.addingTimeInterval(130), presentation: .hidden) == nil)
        precondition(timer.nextWake(at: now.addingTimeInterval(130), presentation: .expanded) == now.addingTimeInterval(152.5))
        timer.start(at: now.addingTimeInterval(140))
        precondition(timer.running && timer.remaining(at: now.addingTimeInterval(140)) == 60)
        timer.reset(); timer.setMinutes(999); precondition(timer.duration == 10800)
        let oldFocus = Data(#"{"order":["focus","agenda","timer","clock"],"enabled":["focus","timer","agenda"]}"#.utf8)
        let merged = try JSONDecoder().decode(HairlineLayoutPreferences.self, from: oldFocus)
        precondition(merged.visibleModules == [.timer, .agenda] && !merged.order.contains(.focus), "migrate both legacy modules into a single card")
        var fluid = HairlineLayoutPreferences()
        fluid.enabled = [.clock, .agenda, .media, .shelf, .systemGlance]
        let empty = HairlineLayoutPlan(preferences: fluid, displayWidth: 1440, displayHeight: 900)
        precondition(empty.rows.flatMap(\.modules) == [.agenda] && empty.footerHeight == 0)
        let filled = HairlineLayoutPlan(preferences: fluid, displayWidth: 1440, displayHeight: 900,
                                       content: HairlineContentState(calendarCount: 3, reminderCount: 4, mediaReady: true, shelfCount: 2))
        precondition(filled.rows.flatMap(\.modules) == [.agenda, .media, .shelf] && filled.height > empty.height)
        precondition(filled.rows.first?.modules == [.agenda, .media] && filled.mediaColumnWidth <= 184)
        let narrow = HairlineLayoutPlan(preferences: fluid, displayWidth: 450, displayHeight: 900,
                                       content: HairlineContentState(mediaReady: true))
        precondition(narrow.rows.map(\.modules) == [[.agenda], [.media]])
        var reordered = fluid
        reordered.move(.media, by: -1)
        // Drag/drop uses one atomic move. Other modules shift rather than
        // exchanging arbitrary positions, and fixed header indices stay put.
        var dragged = fluid
        let headerIndices = dragged.order.indices.filter { dragged.order[$0].isHeaderOrFooter }
        let headers = headerIndices.map { dragged.order[$0] }
        let enabledBeforeDrag = dragged.enabled
        precondition(dragged.bodyModuleDestination(.agenda, movement: 42) == .media)
        precondition(dragged.bodyModuleDestination(.shelf, movement: -86) == .agenda)
        precondition(dragged.bodyModuleDestination(.clock, movement: 43) == nil)
        dragged.move(.shelf, to: .agenda)
        precondition(dragged.order.filter { !$0.isHeaderOrFooter } == [.shelf, .agenda, .media])
        dragged.move(.shelf, to: .media)
        precondition(dragged.order.filter { !$0.isHeaderOrFooter } == [.agenda, .media, .shelf])
        let beforeInvalid = dragged
        dragged.move(.clock, to: .media)
        dragged.move(.agenda, to: .weather)
        dragged.move(.focus, to: .agenda)
        precondition(dragged == beforeInvalid && headerIndices.map { dragged.order[$0] } == headers)
        precondition(dragged.enabled == enabledBeforeDrag)
        let reverse = HairlineLayoutPlan(preferences: reordered, displayWidth: 1440, displayHeight: 900,
                                        content: HairlineContentState(mediaReady: true))
        precondition(reverse.rows.first?.modules == [.media, .agenda])
        var onlyMedia = fluid; onlyMedia.enabled = [.media]
        let mediaOnly = HairlineLayoutPlan(preferences: onlyMedia, displayWidth: 1440, displayHeight: 900,
                                          content: HairlineContentState(mediaReady: true))
        precondition(mediaOnly.rows.map(\.modules) == [[.media]])
        fluid.hideInactiveMedia = false
        let visibleEmptyMedia = HairlineLayoutPlan(preferences: fluid, displayWidth: 1440, displayHeight: 900)
        precondition(visibleEmptyMedia.rows.flatMap(\.modules) == [.agenda, .media])
        fluid.set(.timer, enabled: true)
        let collapsedControls = HairlineLayoutPlan(preferences: fluid, displayWidth: 1440, displayHeight: 900)
        let openedControls = HairlineLayoutPlan(preferences: fluid, displayWidth: 1440, displayHeight: 900,
                                                content: HairlineContentState(timerExpanded: true, glanceExpanded: true))
        precondition(openedControls.rows.prefix(2).flatMap(\.modules) == [.timer, .systemGlance])
        precondition(openedControls.height > collapsedControls.height)
        let narrowHeader = HairlineLayoutPlan(preferences: fluid, displayWidth: 400, displayHeight: 900)
        precondition(narrowHeader.wrapsHeader && narrowHeader.headerHeight > 42)
        var smart = HairlineLayoutPreferences()
        smart.indicatorMedia = true; smart.indicatorEvent = true
        smart.setIndicator(.timer, timer: true)
        precondition(smart.compactContent(timer: "25m", media: "Song", event: "Event") == "25m")
        smart.moveCompactItem(.media, by: -1)
        precondition(smart.compactContent(timer: "25m", media: "Song", event: "Event") == "Song")
        precondition(smart.compactContent(timer: "", media: "", event: "Event") == "Event")
        precondition(HairlineModuleActivity(preferences: smart, open: false, tab: .home).media)
        precondition(HairlineModuleActivity(preferences: smart, open: false, tab: .home).calendar)
        smart.set(.media, enabled: false)
        precondition(!HairlineModuleActivity(preferences: smart, open: false, tab: .home).media)
        smart.compactPriority = [.event,.event]; smart.normalize()
        precondition(smart.compactPriority == [.event,.timer,.media])
        let persisted = try! JSONDecoder().decode(HairlineLayoutPreferences.self, from: JSONEncoder().encode(smart))
        precondition(persisted == smart)
        // Regression: actual Build40 preference order was media, event, timer.
        // An available higher-priority event/track must NOT hide a started timer.
        let storedPriority = Data(#"{"enabled":["clock","timer","media","agenda"],"indicatorTimer":true,"indicatorMedia":true,"indicatorEvent":true,"compactPriority":["media","event","timer"]}"#.utf8)
        var migratedTimer = try JSONDecoder().decode(HairlineLayoutPreferences.self, from: storedPriority)
        precondition(migratedTimer.hasTimerIndicator && migratedTimer.indicatorTimerCustomized)
        precondition(HairlineModuleActivity(preferences:migratedTimer,open:false,tab:.home).timer == .compact)
        var running = HairlineTimerState(); running.setMinutes(1); running.start(at:now)
        precondition(migratedTimer.retractedItems(timer:running.compactLabel(at:now),media:"Song",event:"Event",clock:["12:45","Dec 28"]) == ["1m","12:45","Dec 28","Song"])
        precondition(migratedTimer.retractedItems(timer:running.compactLabel(at:now.addingTimeInterval(1)),media:"",event:"Event",clock:[]) == ["59s","Event"])
        migratedTimer.setIndicator(.timer,timer:false); migratedTimer.save(to:defaults)
        let optedOut = HairlineLayoutPreferences.load(from:defaults)
        precondition(optedOut.indicatorTimerCustomized && !optedOut.hasTimerIndicator)
        precondition(optedOut.retractedItems(timer:"1m",media:"Song",event:"Event",clock:[]) == ["Song"])
        let oldOff = Data(#"{"enabled":["clock","timer"],"indicatorTimer":false}"#.utf8)
        let savedOff = try JSONDecoder().decode(HairlineLayoutPreferences.self,from:oldOff)
        precondition(!savedOff.hasTimerIndicator)
        var newlyEnabled = HairlineLayoutPreferences()
        newlyEnabled.set(.timer,enabled:true)
        precondition(newlyEnabled.hasTimerIndicator)
        // The temporary HUD can never erase a still-running normal indicator.
        let volume = HairlineHUDCue(kind:.volume,level:0.625)!
        let brightness = HairlineHUDCue(kind:.brightness,level:0.82)!
        precondition(volume.percent == 63 && brightness.percent == 82)
        precondition(HairlineHUDCue(kind:.volume,level:.nan) == nil)
        precondition(HairlineHUDCue(kind:.brightness,level:5)?.percent == 100)
        var interrupt = HairlineIndicatorHUDState()
        let oldRevision = interrupt.present(volume)
        let newRevision = interrupt.present(brightness)
        precondition(!interrupt.expire(revision:oldRevision) && interrupt.cue == brightness)
        precondition(interrupt.expire(revision:newRevision) && interrupt.cue == nil)
        precondition(newlyEnabled.compactContent(timer:running.compactLabel(at:now),media:"",event:"") == "1m")
        var toggles = HairlineLayoutPreferences()
        toggles.volumeHUD = true
        precondition(toggles.allowsHUD(.volume) && !toggles.allowsHUD(.brightness))
        print("Hairline fluid layout, timer and expandable header tests passed (migration, natural height, responsive header, visibility, seconds and Done expiry)")
    }
}
