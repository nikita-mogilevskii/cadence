import SwiftUI
import CadenceKit

struct PanelView: View {
    @EnvironmentObject private var store: CycleStore

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HeaderView()

                Divider()

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(store.config.weeks.enumerated()), id: \.element.id) { index, week in
                        WeekRowView(index: index,
                                    week: week,
                                    isCurrent: index == store.currentWeekIndex)
                    }
                }

                HStack {
                    Button {
                        store.removeLastWeek()
                    } label: {
                        Image(systemName: "minus")
                    }
                    .frame(width: 28)
                    .disabled(!store.canRemoveWeek)
                    .help("Remove last week")

                    Spacer()
                    Text("\(store.config.weeks.count) weeks")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()

                    Button {
                        store.addWeek()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .frame(width: 28)
                    .disabled(!store.canAddWeek)
                    .help("Add week")
                }
                .buttonStyle(.glass)

                Divider()

                SetupControls()

                Divider()

                FooterView()
            }
            .padding(12)
        }
        .frame(width: 300)
        .onAppear { store.refresh() }
    }
}

struct HeaderView: View {
    @EnvironmentObject private var store: CycleStore

    var body: some View {
        Group {
            if let name = store.currentWeekName {
                HStack(alignment: .firstTextBaseline) {
                    Text(name)
                        .font(.title3.weight(.semibold))
                    Spacer()
                    Text(store.positionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ready")
                        .font(.title3.weight(.semibold))
                    Text("Pick the current week and rollover day, then press Start.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }
}

struct FooterView: View {
    @EnvironmentObject private var widget: DesktopWidgetController
    @Environment(\.openWindow) private var openWindow
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Show desktop widget", isOn: Binding(
                get: { widget.isVisible },
                set: { _ in widget.toggle() }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)

            if widget.isVisible {
                Picker("", selection: Binding(
                    get: { widget.settingsStore.settings.level },
                    set: { widget.setLevel($0) }
                )) {
                    ForEach(WidgetLevel.allCases, id: \.self) { level in
                        Text(level.label).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
            }

            HStack(spacing: 10) {
                Button("Open board...") {
                    openWindow(id: BoardWindowView.windowID)
                    // LSUIElement apps do not come forward on their own.
                    NSApp.activate()
                }
                .buttonStyle(.plain)
                .font(.caption)

                Button("Set up...") {
                    openWindow(id: SetupView.windowID)
                    NSApp.activate()
                }
                .buttonStyle(.plain)
                .font(.caption)
            }

            HStack {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .onChange(of: launchAtLogin) { _, wanted in
                        LoginItem.set(wanted)
                        launchAtLogin = LoginItem.isEnabled  // reverts if registration failed
                    }
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { launchAtLogin = LoginItem.isEnabled }
    }
}
