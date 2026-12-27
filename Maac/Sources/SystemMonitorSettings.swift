import SwiftUI
import AppKit

private struct MonitorGraph: View {
    let values: [Double?]
    let ceiling: Double?
    var color: Color = .accentColor
    var body: some View {
        GeometryReader { geo in
            let upper = max(1, ceiling ?? ((values.compactMap { $0 }.max() ?? 1) * 1.15))
            ZStack {
                Path { path in
                    for fraction in [0.25, 0.5, 0.75] {
                        let y = geo.size.height * fraction
                        path.move(to: .init(x: 0, y: y)); path.addLine(to: .init(x: geo.size.width, y: y))
                    }
                }.stroke(.secondary.opacity(0.13), lineWidth: 0.6)
                Path { path in
                    var continuing = false
                    for (i, sample) in values.enumerated() {
                        guard let sample, sample.isFinite else { continuing = false; continue }
                        let x = geo.size.width * Double(i) / Double(max(1, values.count - 1))
                        let y = geo.size.height * (1 - min(1, max(0, sample / upper)))
                        if continuing { path.addLine(to: CGPoint(x: x, y: y)) }
                        else { path.move(to: CGPoint(x: x, y: y)); continuing = true }
                    }
                }.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }.accessibilityLabel("Recent samples")
    }
}

struct SystemMonitorDetailsView: View {
    @ObservedObject var monitor: SystemMonitor
    var compact = true
    private var data: MonitorSnapshot { monitor.snapshot }
    private var unit: MonitorRateUnit { monitor.preferences.rateUnit }
    private func bytes(_ value: UInt64?) -> String {
        value.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .memory) } ?? "—"
    }
    private func graph(_ metric: MonitorMetric) -> some View {
        let isPercent = [MonitorMetric.cpu, .ram, .gpu, .battery, .storage].contains(metric)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(metric.title, systemImage: metric.icon).font(.caption.weight(.medium))
                Spacer(minLength: 4)
                Text(data.text(metric, unit: unit)).font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1)
            }
            if !monitor.preferences.isMinimal { MonitorGraph(values: monitor.points.map { $0.value(metric) }, ceiling: isPercent ? 100 : nil).frame(height: 32) }
        }.padding(9).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
    }
    private func line(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 8) { Text(title).foregroundStyle(.secondary); Spacer(minLength: 8); Text(detail).monospacedDigit().lineLimit(1) }.font(.caption)
    }
    private func leaders(_ processes: [ProcessLoad], cpu: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(cpu ? "Top CPU" : "Top resident RAM").font(.caption.weight(.semibold))
            if processes.isEmpty { Text("Measuring…").font(.caption).foregroundStyle(.secondary) }
            ForEach(processes) { process in
                HStack(spacing: 5) {
                    Text(process.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(cpu ? String(format: "%.0f%%", process.cpu) : bytes(process.memoryBytes)).monospacedDigit()
                }.font(.caption2)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let alert = monitor.alertMessage { Label(alert, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) { graph(.cpu); graph(.ram); graph(.gpu); graph(.power) }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("Network", systemImage: "arrow.up.arrow.down").font(.caption.weight(.semibold))
                    Spacer(); Text(data.networkInterfaces.isEmpty ? "No measured Wi-Fi/Ethernet" : data.networkInterfaces.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack {
                    Text("↓ " + unit.format(data.download)).monospacedDigit().font(.caption.weight(.medium))
                    Spacer(); Text("↑ " + unit.format(data.upload)).monospacedDigit().font(.caption.weight(.medium))
                }
                if !monitor.preferences.isMinimal {
                    HStack(spacing: 8) {
                        MonitorGraph(values: monitor.points.map(\.download), ceiling: nil, color: .green)
                        MonitorGraph(values: monitor.points.map(\.upload), ceiling: nil, color: .blue)
                    }.frame(height: 30)
                }
                Text("Physical Wi-Fi/Ethernet counters · VPN not double-counted · measured rate, not link speed").font(.caption2).foregroundStyle(.secondary)
            }.padding(10).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            VStack(spacing: 5) {
                line("Memory used (estimate)", "\(bytes(data.memoryUsed)) / \(bytes(data.memoryTotal))")
                line("Memory pressure", monitor.pressure)
                line("Swap", bytes(data.swapUsed))
                line("Disk available", data.text(.storage))
                line("Battery", data.text(.battery))
                line("Thermal state", data.thermal)
                line("Temperature", "Not exposed by macOS")
            }
            if !monitor.preferences.isMinimal {
            Divider()
            HStack(alignment: .top, spacing: 12) {
                leaders(Array(data.processes.sorted { $0.cpu > $1.cpu }.prefix(5)), cpu: true)
                Divider()
                leaders(Array(data.processes.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(5)), cpu: false)
            }
            Text("CPU per process can exceed 100% across multiple cores. GPU and power estimates depend on hardware; unavailable readings stay blank.")
                .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
    var body: some View {
        if compact { ScrollView { content.padding(12) }.frame(width: 380, height: 480) }
        else { content }
    }
}

struct SystemMonitorSettings: View {
    @ObservedObject var monitor: SystemMonitor
    private var prefs: MonitorPreferences { monitor.preferences }
    private func bind<Value>(_ key: WritableKeyPath<MonitorPreferences, Value>) -> Binding<Value> {
        Binding(get: { monitor.preferences[keyPath: key] }, set: { value in monitor.updatePreferences { $0[keyPath: key] = value } })
    }
    @ViewBuilder private func menuRepresentation(_ presentation: (title:String,image:NSImage?)) -> some View {
        if let image = presentation.image {
            Image(nsImage:image).renderingMode(.template)
                .resizable().aspectRatio(contentMode:.fit)
                .frame(maxWidth:image.size.width,maxHeight:image.size.height)
                .accessibilityLabel(presentation.title + ", recent trend")
        } else {
            Text(presentation.title).font(.system(size:11)).lineLimit(1).truncationMode(.tail).monospacedDigit()
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Menu bar preview").font(.caption.weight(.semibold))
                HStack(spacing: 8) {
                    Image(systemName: "apple.logo")
                    Text("Finder").fontWeight(.semibold)
                    Spacer(minLength: 5)
                    menuRepresentation(monitor.statusPresentation())
                    Image(systemName: "wifi"); Text("9:41").fixedSize()
                }.font(.caption).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))
                Toggle("Show System Monitor in menu bar", isOn: bind(\.statusVisible))
                Text(prefs.statusVisible ? "Choose only the readings you need. Click the menu bar item for full details." : "Preview only — the menu bar item is currently hidden.").font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
                ForEach(MonitorMetric.allCases) { metric in
                    let selected = prefs.metrics.contains(metric)
                    Button {
                        monitor.updatePreferences { p in
                            if p.metrics.contains(metric) { p.metrics.removeAll { $0 == metric } } else { p.metrics.append(metric) }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { Image(systemName: metric.icon); Text(metric.title).font(.caption.weight(.medium)); Spacer(minLength: 2); Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(selected ? Color.accentColor : Color.secondary) }
                            Text(monitor.snapshot.text(metric, unit: prefs.rateUnit)).font(.system(size: 12, weight: .semibold)).lineLimit(1).monospacedDigit()
                        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.09)))
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            VStack(alignment:.leading,spacing:9) {
                HStack { Text("Menu bar appearance").font(.headline); Spacer(); Text("Example readings").font(.caption).foregroundStyle(.secondary) }
                HStack(spacing:8) {
                    ForEach(MonitorDisplay.allCases) { style in
                        Button {
                            monitor.updatePreferences { $0.display = style }
                        } label: {
                            VStack(alignment:.leading,spacing:6) {
                                menuRepresentation(SystemMonitor.appearanceExample(style))
                                    .padding(.horizontal,7).frame(maxWidth:.infinity,minHeight:34)
                                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:7))
                                HStack {
                                    Text(style.title).font(.subheadline.weight(.medium))
                                    Spacer(minLength:2)
                                    Image(systemName:prefs.display == style ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(prefs.display == style ? Color.accentColor : Color.secondary)
                                }
                                Text(style == .text ? "Current values only" : "Current values and recent trend").font(.caption).foregroundStyle(.secondary)
                            }.padding(9).frame(maxWidth:.infinity,alignment:.leading)
                                .background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
                                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(prefs.display == style ? Color.accentColor : Color.secondary.opacity(0.16),lineWidth:prefs.display == style ? 2 : 1))
                        }.buttonStyle(.plain).accessibilityAddTraits(prefs.display == style ? .isSelected : [])
                    }
                }
                Text("Mini graph uses the last eight samples at the same refresh interval. Network and power trends scale to their observed range; percent readings use 0–100%.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Network units", selection: bind(\.rateUnit)) { ForEach(MonitorRateUnit.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
            Toggle("Minimal mode (no detail graphs or process scan)", isOn: Binding(get: { prefs.isMinimal }, set: { v in monitor.updatePreferences { $0.minimalMode = v } }))
            Picker("Refresh interval", selection: Binding(get: { prefs.cadence }, set: { v in monitor.updatePreferences { $0.refreshSeconds = v } })) {
                ForEach([1, 2, 5, 10, 15, 30], id: \.self) { Text("\($0) sec").tag($0) }
            }
            Text("When no visible module needs metrics and alerts are off, Pulse does not sample at all.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("Live system overview").font(.headline)
            SystemMonitorDetailsView(monitor: monitor, compact: false)
            Divider()
            Toggle("High CPU / RAM alerts", isOn: bind(\.alerts))
            if prefs.alerts {
                HStack { Text("Threshold"); Slider(value: bind(\.threshold), in: 50...99, step: 1); Text("\(Int(prefs.threshold))%").monospacedDigit() }.font(.caption)
                Text("Alert after 30 seconds of high load, at most once every 5 minutes.").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Low storage alerts", isOn: Binding(get: { prefs.monitorsStorage }, set: { v in monitor.updatePreferences { $0.storageAlerts = v } }))
            if prefs.monitorsStorage {
                HStack {
                    Text("Free space below")
                    TextField("GB", value: Binding(get: { prefs.storageThreshold }, set: { v in monitor.updatePreferences { $0.minimumFreeGB = v } }), format: .number)
                        .frame(width: 65).multilineTextAlignment(.trailing)
                    Text("GB")
                }.font(.caption)
            }
            if prefs.wantsAlerts {
                Toggle("Send macOS notifications", isOn: Binding(get: { prefs.notifications }, set: monitor.setNotifications))
                if let message = monitor.notificationPermission { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .onAppear { monitor.setDetailsVisible(true, consumer: "settings") }
        .onDisappear { monitor.setDetailsVisible(false, consumer: "settings") }
    }
}
