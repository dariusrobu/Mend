import AppKit
import SwiftUI

struct CompactHairlineContent: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject var ui: OverlayUI
    @ObservedObject var shelf: ShelfStore
    @ObservedObject var calendar: CalendarStore
    @ObservedObject var media: SystemMediaStore
    @ObservedObject var weather: WeatherStore
    @ObservedObject var reminders: ReminderStore
    let layoutChanged: () -> Void
    let close: () -> Void
    let showSettings: () -> Void
    let dragStart: () -> Void
    let dragEnd: () -> Void

    private var homeSize: NSSize {
        HomePresentation.size(media: media, calendar: calendar,
                              shelf: shelf, isDragging: ui.isDragging,
                              selectedDate: ui.selectedDate)
    }

    var body: some View {
        Group {
            if ui.tab == .home {
                HairlineHome(ui: ui, shelf: shelf, calendar: calendar, media: media, weather: weather,
                             reminders: reminders,
                             isDragging: ui.isDragging, open: open,
                             showSettings: showSettings,
                             dragStart: dragStart, dragEnd: dragEnd)
            } else {
                detail
            }
        }
        .frame(width: ui.tab == .home ? homeSize.width : 480,
               height: ui.tab == .home ? homeSize.height : 342)
        .foregroundStyle(Color(nsColor: .labelColor))
        .background {
            if ui.tab == .home {
                NotchPanelShape()
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(reduceTransparency ? 0.96 : 0.62))
                    .overlay { NotchPanelShape().strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.8) }
            } else {
                NotchPanelShape()
                    .fill(Color(nsColor: .windowBackgroundColor).opacity(0.96))
                    .overlay { NotchPanelShape().strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.8) }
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
                case .media: SystemMediaView(store: media)
                case .home: EmptyView()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func open(_ tab: HairlineTab) {
        withAnimation(.easeInOut(duration: 0.16)) { ui.tab = tab }
        if tab == .calendar { calendar.activate() }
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
