import SwiftUI
import CadenceKit

struct SetupControls: View {
    @EnvironmentObject private var store: CycleStore

    @State private var weekNumber = 1
    @State private var weekday = CycleConfig.monday

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Current week", selection: $weekNumber) {
                ForEach(1...store.config.weeks.count, id: \.self) { number in
                    Text(store.config.weeks[number - 1].name).tag(number)
                }
            }
            .font(.caption)

            Picker("Rolls on", selection: $weekday) {
                ForEach(1...7, id: \.self) { day in
                    Text(Calendar.current.weekdaySymbols[day - 1]).tag(day)
                }
            }
            .font(.caption)

            Button(store.currentWeekIndex != nil ? "Apply" : "Start cycle") {
                store.startCycle(currentWeekNumber: weekNumber, rolloverWeekday: weekday)
            }
            .buttonStyle(.glassProminent)
            .frame(maxWidth: .infinity)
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
    }
}
