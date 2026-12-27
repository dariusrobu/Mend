import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct KeepAwakeSettings: View {
    @ObservedObject var controller: KeepAwakeController
    @State private var choosingProcess = false
    @State private var processQuery = ""
    private func binding<T>(_ key: WritableKeyPath<KeepAwakePreferences,T>) -> Binding<T> {
        Binding(get:{controller.preferences[keyPath:key]},set:{value in controller.updatePreferences { $0[keyPath:key] = value }})
    }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Label(controller.power.description,systemImage:controller.power.source == .external ? "powerplug" : "battery.50percent").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if controller.isActive { Button("Stop",role:.destructive) { controller.stop() }.buttonStyle(.bordered) }
                Button(controller.isActive ? "Start new session" : "Start session") { controller.startSelected() }.buttonStyle(.borderedProminent)
                    .disabled(KeepAwakePolicy.block(controller.preferences,power:controller.power) != nil)
            }
            if let blocked = KeepAwakePolicy.block(controller.preferences,power:controller.power) { Text(blocked).font(.caption).foregroundStyle(.orange) }
            Text("Keep awake").font(.headline)
            HStack(spacing:10) {
                ForEach(KeepAwakeMode.allCases) { mode in
                    Button { controller.updatePreferences { $0.mode = mode } } label: {
                        VStack(spacing:7) {
                            Image(systemName:mode == .system ? "laptopcomputer" : "display").font(.system(size:25))
                            Text(mode.title).font(.subheadline.weight(.semibold))
                            Text(mode == .system ? "Display can sleep" : "Display stays on").font(.caption2).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity).padding(12)
                            .background(controller.preferences.mode == mode ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
                            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(controller.preferences.mode == mode ? Color.accentColor : Color.secondary.opacity(0.15)))
                    }.buttonStyle(.plain).accessibilityAddTraits(controller.preferences.mode == mode ? .isSelected : [])
                }
            }
            Text("Duration").font(.headline)
            HStack {
                ForEach([15,30,60,120],id:\.self) { minutes in
                    Button(minutes < 60 ? "\(minutes) min" : "\(minutes/60) hr") { controller.updatePreferences { $0.minutes = minutes; $0.indefinite = false } }
                        .buttonStyle(.bordered).tint(!controller.preferences.indefinite && controller.preferences.minutes == minutes ? .accentColor : .secondary)
                }
                Button("Until stopped") { controller.updatePreferences { $0.indefinite = true } }.buttonStyle(.bordered).tint(controller.preferences.indefinite ? .accentColor : .secondary)
            }
            HStack {
                Text("Custom minutes").foregroundStyle(.secondary)
                Spacer()
                TextField("Minutes",value:binding(\.minutes),format:.number).frame(width:65).multilineTextAlignment(.trailing)
                Stepper("",value:binding(\.minutes),in:1...1440,step:5).labelsHidden()
            }.disabled(controller.preferences.indefinite)
            Divider()
            HStack {
                Text("Until a process finishes").font(.headline)
                Spacer()
                Button("Choose running process…") {
                    processQuery = ""; choosingProcess = true; controller.loadProcessChoices()
                }.buttonStyle(.bordered)
            }
            Text("Keep the Mac awake until a render, build or other running process exits.").font(.caption).foregroundStyle(.secondary)
            .popover(isPresented: $choosingProcess) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack { Text("Running processes").font(.headline); Spacer(); Button("Refresh") { controller.loadProcessChoices() } }
                    TextField("Search process name or PID", text: $processQuery).textFieldStyle(.roundedBorder)
                    if controller.loadingProcesses { ProgressView() }
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            ForEach(controller.processes.filter { processQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(processQuery) || String($0.pid).contains(processQuery) }) { p in
                                Button {
                                    controller.startProcess(p); choosingProcess = false
                                } label: { HStack { Text(p.name).lineLimit(1); Spacer(); Text("PID \(p.pid)").foregroundStyle(.secondary) }.contentShape(Rectangle()) }
                                    .buttonStyle(.plain).padding(.vertical, 4)
                            }
                        }
                    }.frame(height: 230)
                }.padding(16).frame(width: 350)
                    .onDisappear { controller.clearProcessChoices() }
            }
            Toggle("Quick start/stop shortcut (⌃⌥A)", isOn: Binding(get: { controller.preferences.usesShortcut }, set: { v in controller.updatePreferences { $0.shortcutEnabled = v } }))
            Text(controller.shortcutStatus).font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("Safety").font(.headline)
            Toggle("Only on external power",isOn:binding(\.onlyOnPower))
            Toggle("Stop when battery is low",isOn:binding(\.batteryProtection))
            if controller.preferences.batteryProtection {
                HStack { Text("Stop at \(controller.preferences.minimumBattery)%").foregroundStyle(.secondary); Slider(value:Binding(get:{Double(controller.preferences.minimumBattery)},set:{value in controller.updatePreferences { $0.minimumBattery = Int(value) }}),in:5...80,step:5) }
            }
            Divider()
            Text("Automatic sessions (optional)").font(.headline)
            Toggle("While connected to power",isOn:binding(\.automaticOnPower))
            HStack { Text("While these apps are open"); Spacer(); Button("Add app…",action:pickApp) }
            if controller.preferences.apps.isEmpty { Text("No apps selected").font(.caption).foregroundStyle(.secondary) }
            ForEach(controller.preferences.apps) { app in
                HStack { Image(nsImage:NSWorkspace.shared.icon(forFile:app.path)).resizable().frame(width:22,height:22); Text(app.name).lineLimit(1); Spacer(); Button { controller.updatePreferences { $0.apps.removeAll { $0.id == app.id } } } label:{Image(systemName:"minus.circle")}.buttonStyle(.plain).accessibilityLabel("Remove \(app.name)") }
            }
            Text("Automatic sessions end when no trigger matches. Stop pauses matching triggers until they reset. Mend does not override lid closure or forced sleep.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func pickApp() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.applicationBundle]; panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false; panel.canChooseFiles = true; panel.directoryURL = URL(fileURLWithPath:"/Applications")
        MendNativePicker.present(panel) { result in
            guard result == .OK else { return }
            let apps = panel.urls.compactMap { url -> KeepAwakeApp? in
                guard let bundle = Bundle(url:url), let id = bundle.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return nil }
                return KeepAwakeApp(id:id,name:(bundle.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String) ?? url.deletingPathExtension().lastPathComponent,path:url.path)
            }
            controller.updatePreferences { $0.apps.append(contentsOf:apps) }
        }
    }
}
