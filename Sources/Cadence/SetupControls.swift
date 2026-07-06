import SwiftUI
import CadenceKit

struct SetupControls: View {
    @EnvironmentObject private var store: CycleStore

    @State private var weekNumber = 1
    @State private var weekday = CycleConfig.monday

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading) {
                GridRow {
                    Text("Current week")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Current week", selection: $weekNumber) {
                        ForEach(1...store.config.weeks.count, id: \.self) { number in
                            Text(store.config.weeks[number - 1].name).tag(number)
                        }
                    }
                    .labelsHidden()
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GridRow {
                    Text("Rolls on")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Rolls on", selection: $weekday) {
                        ForEach(1...7, id: \.self) { day in
                            Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
                        }
                    }
                    .labelsHidden()
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if store.currentWeekIndex == nil {
                Button("Start cycle") {
                    store.startCycle(currentWeekNumber: weekNumber, rolloverWeekday: weekday)
                }
                .buttonStyle(.glassProminent)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            weekday = store.config.rolloverWeekday
            if let index = store.currentWeekIndex {
                weekNumber = index + 1
            }
        }
        .onChange(of: store.config.weeks.count) { _, count in
            weekNumber = min(weekNumber, count)
        }
        .onChange(of: store.currentWeekIndex) { _, index in
            if let index {
                weekNumber = index + 1
            }
        }
        .onChange(of: store.config.rolloverWeekday) { _, day in
            weekday = day
        }
        .onChange(of: weekNumber) { _, newNumber in
            guard store.currentWeekIndex != nil,
                  newNumber != store.currentWeekIndex.map({ $0 + 1 }) else { return }
            store.startCycle(currentWeekNumber: newNumber, rolloverWeekday: weekday)
        }
        .onChange(of: weekday) { _, newDay in
            guard store.currentWeekIndex != nil,
                  newDay != store.config.rolloverWeekday else { return }
            store.startCycle(currentWeekNumber: weekNumber, rolloverWeekday: newDay)
        }
    }
}
