import AppKit
import SwiftUI

struct CompactHairlineContent: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject var ui: OverlayUI
    let shelf: ShelfStore
    let calendar: CalendarStore
    let media: SystemMediaStore
    let weather: WeatherStore
    let reminders: ReminderStore
    @ObservedObject var settings: HairlineSettings
    let clock: HairlineClockStore
    let timer: HairlineTimerStore
    let monitor: SystemMonitor
    let layoutChanged: () -> Void
    let close: () -> Void
    let showSettings: () -> Void
    let addReminder: () -> Void
    let addEvent: () -> Void
    let dragStart: () -> Void
    let dragEnd: () -> Void

    var body: some View {
        Group {
            if !ui.expanded {
                Color.clear
            } else if ui.tab == .home {
                HairlineHome(ui: ui, shelf: shelf, calendar: calendar, media: media, weather: weather,
                             reminders: reminders, settings: settings, clock: clock, timer: timer, monitor: monitor,
                             open: open, showSettings: showSettings, close: close, addReminder: addReminder, addEvent: addEvent,
                             dragStart: dragStart, dragEnd: dragEnd)
            } else {
                detail
            }
        }
        .frame(width: ui.tab == .home ? ui.homePlan.width : ui.detailSize.width,
               height: ui.tab == .home ? ui.homePlan.height : ui.detailSize.height)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.22), radius: 1, x: 0, y: 1)
        .background {
            if ui.expanded {
                HairlineStyle.glassSurface(NotchPanelShape(),
                                           solid: settings.layout.surface == .solid || reduceTransparency,
                                           strength: settings.layout.clampedGlassTint)
            }
        }
        .clipShape(NotchPanelShape())
    }

    private var detail: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { ui.tab = .home }
                    layoutChanged()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 24)
                }.buttonStyle(.plain).help("Back")
                Text(title(for: ui.tab))
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(1.4).foregroundStyle(.white.opacity(0.62))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 24, height: 24)
                }.buttonStyle(.plain).help("Close")
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            Group {
                switch ui.tab {
                case .shelf: ShelfView(store: shelf, dragStarted: dragStart, dragEnded: dragEnd)
                case .calendar: HairlineCalendarView(store: calendar)
                case .media: SystemMediaView(store: media, preferredSource: settings.layout.preferredMediaSource)
                case .home: EmptyView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func open(_ tab: HairlineTab) {
        withAnimation(.easeInOut(duration: 0.16)) { ui.tab = tab }
        layoutChanged()
    }

    private func title(for tab: HairlineTab) -> String {
        switch tab {
        case .home: "HAIRLINE"
        case .shelf: "SHELF"
        case .calendar: "CALENDAR"
        case .media: "NOW PLAYING"
        }
    }
}
