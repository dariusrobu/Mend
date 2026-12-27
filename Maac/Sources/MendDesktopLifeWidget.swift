import AppKit
import SwiftUI

struct MendDesktopLifeInspector: View {
    @Binding var options: MendDesktopLifeOptions
    @State private var draftBirthDate: Date

    init(options: Binding<MendDesktopLifeOptions>) {
        self._options = options
        let calendar = MendDesktopLifeDate.calendar()
        let suggestedDate = calendar.date(byAdding: .year, value: -25, to: Date()) ?? Date()
        _draftBirthDate = State(initialValue: min(Date(), options.wrappedValue.birthday?.date(in: calendar) ?? suggestedDate))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Life").font(.subheadline.weight(.semibold))
            DatePicker("Birth date", selection: $draftBirthDate, in: earliestBirth...Date(), displayedComponents: .date)
            HStack {
                Button(options.birthday == nil ? "Set birth date" : "Update birth date") {
                    options.birthday = MendDesktopLifeDate(draftBirthDate)
                }.disabled(options.birthday == MendDesktopLifeDate(draftBirthDate))
                if options.birthday != nil {
                    Button("Clear", role: .destructive) { options.birthday = nil }.buttonStyle(.borderless)
                }
            }
            Stepper("Target age: \(options.targetYears) years", value: $options.targetYears, in: MendDesktopLifeOptions.targetRange)
            Picker("Display", selection: $options.mode) {
                ForEach(MendDesktopLifeMode.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Picker("Units", selection: $options.unit) {
                ForEach(MendDesktopLifeUnit.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            Text("Local planning visualization using your chosen target age, not a medical or personal lifespan prediction. Birth date is saved in Mend’s local settings.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: options.birthday) { _, birthday in
            if let date = birthday?.date(in: MendDesktopLifeDate.calendar()) { draftBirthDate = date }
        }
    }

    private var earliestBirth: Date {
        MendDesktopLifeDate(year: 1800, month: 1, day: 1).date(in: MendDesktopLifeDate.calendar()) ?? Date.distantPast
    }
}

struct MendDesktopLifeWidget: View {
    let widget: MendDesktopWidget
    @State private var now = Date()
    @State private var clockRevision = UUID()

    var body: some View {
        let options = widget.life ?? MendDesktopLifeOptions()
        let appearance = widget.appearance
        Group {
            if let progress = MendDesktopLifeProgress.calculate(options, now: now) {
                if options.mode == .grid { grid(progress, appearance) }
                else { countdown(progress, appearance) }
            } else {
                VStack(spacing: 7) {
                    Image(systemName: "square.grid.3x3.fill").font(.title2).opacity(0.8)
                    Text("Life").font(appearance.font(18, weight: .semibold))
                    Text("Set your birth date and target age in Desktop Settings.")
                        .font(appearance.font(11)).multilineTextAlignment(.center).opacity(0.75)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // One scheduled update at the actual local midnight (including DST).
        // System date/time-zone events recompute that schedule, with no minute
        // or second polling. SwiftUI cancels this on stack hide/disconnect.
        .task(id: clockRevision) {
            now = Date()
            while !Task.isCancelled {
                let next = MendDesktopLifeProgress.nextDay(after: now)
                let seconds = max(1, next.timeIntervalSinceNow + 0.1)
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                now = Date()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in dateChanged() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in dateChanged() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in dateChanged() }
    }

    private func dateChanged() {
        now = Date()
        clockRevision = UUID()
    }

    private func percentage(_ progress: MendDesktopLifeProgress) -> String {
        String(format: "%.1f%% elapsed", progress.percentElapsed)
    }

    private func stats(_ progress: MendDesktopLifeProgress) -> String {
        "\(progress.remainingUnits.formatted()) / \(progress.totalUnits.formatted()) \(progress.unit.rawValue) remaining"
    }

    private func grid(_ progress: MendDesktopLifeProgress, _ appearance: MendDesktopAppearance) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text("Life").font(appearance.font(13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 3)
                Text(percentage(progress)).font(appearance.font(12, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(stats(progress)).font(appearance.font(11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.5)
            MendDesktopLifeGrid(progress: progress, remainingColor: appearance.text.color.opacity(0.15))
                .frame(minHeight: 18, maxHeight: .infinity)
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(MendDesktopLifeGrid.elapsedColor).frame(width: 7, height: 7)
                Text("Elapsed")
                RoundedRectangle(cornerRadius: 2).fill(appearance.text.color.opacity(0.15)).frame(width: 7, height: 7)
                Text("Remaining")
                Spacer(minLength: 2)
                Text(progress.unitsPerCell == 1 ? "1 cell = 1 \(String(progress.unit.rawValue.dropLast()))" : "≤\(progress.unitsPerCell) \(progress.unit.rawValue) / cell")
            }
            .font(appearance.font(9)).lineLimit(1).minimumScaleFactor(0.5).opacity(0.85)
            if progress.targetReached {
                Text("Chosen target age reached").font(appearance.font(10)).opacity(0.75).lineLimit(1)
            } else {
                Text("Partial periods included · chosen target, not a prediction")
                    .font(appearance.font(8)).opacity(0.65).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func countdown(_ progress: MendDesktopLifeProgress, _ appearance: MendDesktopAppearance) -> some View {
        VStack(spacing: 4) {
            Text("Life · \(percentage(progress))").font(appearance.font(12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
            Text(progress.remainingUnits.formatted()).font(appearance.font(40, weight: .semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.35)
            Text("\(progress.unit.rawValue) remaining of \(progress.totalUnits.formatted())")
                .font(appearance.font(12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.5)
            ProgressView(value: progress.percentElapsed / 100).tint(MendDesktopLifeGrid.elapsedColor).controlSize(.small)
            Text(progress.targetReached ? "Chosen target age reached" : "Partial periods included · chosen target, not a prediction")
                .font(appearance.font(9)).lineLimit(1).minimumScaleFactor(0.6).opacity(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A single canvas, never hundreds or thousands of live SwiftUI subviews.
struct MendDesktopLifeGrid: View {
    static let elapsedColor = Color(red: 0.19, green: 0.70, blue: 0.36)
    let progress: MendDesktopLifeProgress
    let remainingColor: Color

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0, progress.cellCount > 0 else { return }
            let cells = progress.cellCount
            let aspect = max(0.15, min(12, size.width / size.height))
            let columns = min(cells, max(1, Int(ceil(sqrt(Double(cells) * Double(aspect))))))
            let rows = (cells + columns - 1) / columns
            let pitch = min(size.width / CGFloat(columns), size.height / CGFloat(rows))
            let side = max(0.1, pitch - min(2, pitch*0.17))
            let left = (size.width - pitch*CGFloat(columns))/2
            let top = (size.height - pitch*CGFloat(rows))/2
            for index in 0..<cells {
                let x = left + CGFloat(index%columns)*pitch + (pitch-side)/2
                let y = top + CGFloat(index/columns)*pitch + (pitch-side)/2
                let rect = CGRect(x: x, y: y, width: side, height: side)
                let radius = min(2,side*0.16)
                let shape = Path(roundedRect: rect, cornerRadius: radius)
                context.fill(shape, with: .color(remainingColor))
                let fraction = progress.fillFraction(at: index)
                if fraction > 0 {
                    if fraction >= 0.999 {
                        context.fill(shape, with: .color(Self.elapsedColor))
                    } else {
                        var clipped = context
                        clipped.clip(to: shape)
                        clipped.fill(Path(CGRect(x: rect.minX,y:rect.minY,width:rect.width*fraction,height:rect.height)), with: .color(Self.elapsedColor))
                    }
                }
            }
        }
        .accessibilityLabel("Life grid, \(progress.cellCount) cells, each represents up to \(progress.unitsPerCell) \(progress.unit.rawValue).")
    }
}
