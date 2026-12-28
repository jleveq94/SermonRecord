import SermonCore
import SwiftUI

struct ScheduleView: View {
    @Environment(AppModel.self) private var model
    @State private var editingService: WeeklyService?
    @State private var editingSpecial: SpecialService?
    @State private var changing: Occurrence?

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                heading("Every week") {
                    Button("Add Service…") { editingService = WeeklyService(name: "Sunday Service", weekday: 1, start: TimeOfDay(9), end: TimeOfDay(10, 30)) }
                }
                List {
                    ForEach(model.schedule.weekly.sorted { ($0.weekday, $0.start) < ($1.weekday, $1.start) }) { service in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(service.name).font(Brand.title(17))
                                Text("\(Calendar.current.weekdaySymbols[service.weekday - 1]), \(timeText(service.start)) to \(timeText(service.end))").foregroundStyle(Brand.softInk)
                            }
                            Spacer()
                            if !service.isEnabled { Text("Off").foregroundStyle(Brand.softInk) }
                            Button("Edit…") { editingService = service }
                        }.padding(.vertical, 6).listRowSeparatorTint(Brand.line)
                    }
                }
                .listStyle(.inset).padding(.vertical, 4).card()
                .overlay { if model.schedule.weekly.isEmpty { Text("Add your weekly services here.").foregroundStyle(Brand.softInk) } }
            }
            VStack(alignment: .leading, spacing: 10) {
                heading("Coming up") {
                    Button("Add Special Service…") {
                        editingSpecial = SpecialService(name: "Special Service", day: Day(Date(), calendar: model.calendar), start: TimeOfDay(18), end: TimeOfDay(19, 30))
                    }
                }
                List(upcoming) { row($0) }
                    .listStyle(.inset).padding(.vertical, 4).card()
                    .overlay { if upcoming.isEmpty { Text("Nothing scheduled.").foregroundStyle(Brand.softInk) } }
            }
        }
        .padding(20)
        .sheet(item: $editingService) { service in ServiceEditor(service: service) }
        .sheet(item: $editingSpecial) { special in SpecialEditor(special: special) }
        .sheet(item: $changing) { occurrence in ChangeEditor(occurrence: occurrence) }
    }

    private var upcoming: [Occurrence] {
        model.schedule.occurrences(from: model.now, to: model.now.addingTimeInterval(42 * 86_400), calendar: model.calendar, includeSkipped: true)
    }

    private func heading(_ title: String, @ViewBuilder button: () -> some View) -> some View {
        HStack { Text(title).font(Brand.title(24)); Spacer(); button() }
    }

    private func row(_ occurrence: Occurrence) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(occurrence.start.formatted(.dateTime.weekday(.wide).month().day())).font(Brand.title(17)).strikethrough(occurrence.isSkipped)
                Text("\(occurrence.name), \(occurrence.start.formatted(date: .omitted, time: .shortened)) to \(occurrence.end.formatted(date: .omitted, time: .shortened))")
                    .foregroundStyle(Brand.softInk).strikethrough(occurrence.isSkipped)
                let details = model.plannedDetails(of: occurrence)
                if !details.title.isEmpty {
                    Text([details.title, details.speaker].filter { !$0.isEmpty }.joined(separator: "  ·  ")).font(.callout)
                }
                if let source = occurrence.timesFrom { Label("From \(source.name)", systemImage: "calendar").font(.caption).foregroundStyle(Brand.softInk) }
            }
            Spacer()
            if occurrence.isSpecial {
                Button("Edit…") { editingSpecial = model.schedule.specials.first { $0.id == occurrence.serviceID } }
            } else if occurrence.isSkipped {
                Text("Skipped").foregroundStyle(Brand.highlight)
                Button("Don't Skip") { model.setSkipped(false, occurrence) }
            } else {
                if occurrence.isChanged { Text("Changed").foregroundStyle(Brand.highlight) }
                Button("Change…") { changing = occurrence }
                Button("Skip") { model.setSkipped(true, occurrence) }
            }
        }.padding(.vertical, 6).listRowSeparatorTint(Brand.line)
    }
}

private func anyDate(_ time: TimeOfDay) -> Date {
    Calendar.current.date(from: DateComponents(year: 2024, month: 1, day: 15, hour: time.hour, minute: time.minute))!
}
private func timeText(_ time: TimeOfDay) -> String { anyDate(time).formatted(date: .omitted, time: .shortened) }

private struct TimePicker: View {
    let title: String
    @Binding var time: TimeOfDay
    var body: some View {
        DatePicker(title, selection: Binding(get: { anyDate(time) }, set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            time = TimeOfDay(c.hour!, c.minute!)
        }), displayedComponents: .hourAndMinute)
    }
}

/// Shared frame for the three editors.
private struct EditorSheet<Fields: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let start, end: TimeOfDay
    var onDelete: (() -> Void)?
    var deleteTitle = "Delete"
    let onSave: () -> Void
    @ViewBuilder let fields: Fields

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(Brand.title(24))
            Form { fields }
            if start == end { Text("Choose a stop time that differs from the start time.").foregroundStyle(.red) }
            else if end < start { Text("This runs past midnight and stops the next day.").foregroundStyle(Brand.softInk) }
            HStack {
                if let onDelete { Button(deleteTitle, role: .destructive) { onDelete(); dismiss() } }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { onSave(); dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(BrandButtonStyle(isMain: true)).disabled(start == end)
            }
        }
        .controlSize(.large).padding(20).frame(width: 460).branded()
    }
}

private struct ServiceEditor: View {
    @Environment(AppModel.self) private var model
    @State var service: WeeklyService
    var body: some View {
        let exists = model.schedule.weekly.contains { $0.id == service.id }
        EditorSheet(title: "Weekly Service", start: service.start, end: service.end,
                    onDelete: exists ? { model.schedule.weekly.removeAll { $0.id == service.id } } : nil) {
            if let index = model.schedule.weekly.firstIndex(where: { $0.id == service.id }) { model.schedule.weekly[index] = service }
            else { model.schedule.weekly.append(service) }
        } fields: {
            TextField("Name", text: $service.name)
            Picker("Day", selection: $service.weekday) {
                ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
            }
            TimePicker(title: "Start recording", time: $service.start)
            TimePicker(title: "Stop recording", time: $service.end)
            Toggle("Record this service", isOn: $service.isEnabled)
        }
    }
}

private struct SpecialEditor: View {
    @Environment(AppModel.self) private var model
    @State var special: SpecialService
    var body: some View {
        let exists = model.schedule.specials.contains { $0.id == special.id }
        EditorSheet(title: "Special Service", start: special.start, end: special.end,
                    onDelete: exists ? { model.schedule.specials.removeAll { $0.id == special.id } } : nil) {
            if let index = model.schedule.specials.firstIndex(where: { $0.id == special.id }) { model.schedule.specials[index] = special }
            else { model.schedule.specials.append(special) }
        } fields: {
            TextField("Name", text: $special.name)
            DatePicker("Date", selection: Binding(
                get: { special.day.date(at: TimeOfDay(12), calendar: model.calendar) ?? Date() },
                set: { special.day = Day($0, calendar: model.calendar) }), in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
            TimePicker(title: "Start recording", time: $special.start)
            TimePicker(title: "Stop recording", time: $special.end)
        }
    }
}

private struct ChangeEditor: View {
    @Environment(AppModel.self) private var model
    let occurrence: Occurrence
    @State private var start: TimeOfDay
    @State private var end: TimeOfDay

    init(occurrence: Occurrence) {
        self.occurrence = occurrence
        func time(_ date: Date) -> TimeOfDay {
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            return TimeOfDay(c.hour!, c.minute!)
        }
        _start = State(initialValue: time(occurrence.start))
        _end = State(initialValue: time(occurrence.end))
    }

    var body: some View {
        EditorSheet(title: "Change \(occurrence.start.formatted(.dateTime.month().day())) Only", start: start, end: end,
                    onDelete: occurrence.isChanged ? { model.setChange(nil, for: occurrence) } : nil, deleteTitle: "Use Normal Times") {
            model.setChange(.times(start: start, end: end), for: occurrence)
        } fields: {
            TimePicker(title: "Start recording", time: $start)
            TimePicker(title: "Stop recording", time: $end)
        }
    }
}
