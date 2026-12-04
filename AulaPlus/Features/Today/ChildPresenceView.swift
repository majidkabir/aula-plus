import SwiftUI

/// Komme/Gå for one child: status, sick report, ferie/fri and the fixed weekly pickup plan.
struct ChildPresenceView: View {
    let child: Child
    @Environment(DataStore.self) private var data
    @Environment(AppModel.self) private var app

    @State private var plans: Loadable<[DayPlan]>?
    @State private var permissions: PresencePermissions?
    @State private var editing: PlanEdit?
    @State private var pickDay = false
    @State private var pickedDate = Date.now
    @State private var pendingEdit: PlanEdit?
    @State private var showVacation = false
    @State private var confirmSick = false
    @State private var busy = false
    @State private var message: String?

    private var presence: Presence? { data.presence.value?.first { $0.childId == child.id } }
    private var isSick: Bool { presence?.status == .sick }

    var body: some View {
        ThemedList {
            Section {
                HStack(spacing: 14) {
                    ChildAvatar(child: child, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(child.name).font(.headline)
                        Text(child.institutionName).font(.subheadline).foregroundStyle(.secondary)
                        if let s = presence?.status {
                            let color = Palette.color(for: child.id, in: app.children)
                            Label(s.label, systemImage: s.symbol)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(color.opacity(0.16), in: Capsule())
                                .foregroundStyle(color)
                        }
                    }
                }
                .padding(.vertical, 4)
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                HStack(spacing: 12) {
                    if permissions?.canReportSick != false {
                        ActionTile(title: isSick ? String(localized: "Fjern sygemelding") : String(localized: "Meld syg i dag"),
                                   systemImage: isSick ? "cross.case" : "cross.case.fill",
                                   color: isSick ? Color.brand : .red) { confirmSick = true }
                            .disabled(busy)
                    }
                    if permissions?.canAddVacation != false {
                        ActionTile(title: String(localized: "Meld ferie/fri"), systemImage: "sun.max.fill", color: .orange) {
                            showVacation = true
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                let week = WeekdayPlan.week(plans?.value ?? [], childId: child.id)
                if week.contains(where: { $0.plan != nil }) {
                    WeekPlanChart(plans: week.compactMap(\.plan), days: week.map(\.next),
                                  color: Palette.color(for: child.id, in: app.children))
                        .padding(.vertical, 6)
                }
                ForEach(week) { w in
                    Button {
                        editing = PlanEdit(plan: w.plan ?? DayPlan(templateId: nil, childId: child.id, date: w.next, entry: nil, exit: nil,
                                                                   kind: .pickedUpBy, exitWith: nil, comment: nil,
                                                                   isOnVacation: false, repeats: false), oneDay: false)
                    } label: {
                        WeekdayPlanRow(item: w)
                    }
                    .buttonStyle(.plain)
                    .disabled(permissions?.canEditPickup == false)
                }
            } header: {
                Text("Afleveres og hentes – hver uge")
            } footer: {
                Text(permissions?.canEditPickup == false
                     ? "Institutionen tillader ikke at forældre ændrer tider her."
                     : "Tiderne gælder den ugedag i alle uger.")
            }
            Section {
                ForEach(oneOffs) { p in
                    Button { editing = PlanEdit(plan: p, oneDay: true) } label: { OneDayRow(plan: p) }
                        .buttonStyle(.plain)
                }
                Button {
                    pickedDate = .now
                    pickDay = true
                } label: {
                    Label("Ret en enkelt dag", systemImage: "calendar.badge.plus")
                }
            } header: {
                Text("Kun én dag")
            } footer: {
                Text("Ændrer kun den valgte dato. Den faste uge er uændret.")
            }
            .disabled(permissions?.canEditPickup == false)
            PickupPeopleSection(child: child)
            OpeningHoursSection(institutionCodes: [child.institutionCode].compactMap { $0 })
        }
        .scrollContentBackground(.hidden)
        .themedBackground()
        .navigationTitle(child.firstName)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task(id: Week.dayKey(.now)) { await reload() }
        .task { permissions = try? await AulaAPI.shared.presencePermissions(childIds: [child.id]).first }
        .confirmationDialog(isSick ? String(localized: "Fjern sygemelding for \(child.firstName)?") : String(localized: "Meld \(child.firstName) syg i dag?"),
                            isPresented: $confirmSick, titleVisibility: .visible) {
            Button(isSick ? String(localized: "Fjern sygemelding") : String(localized: "Meld syg"), role: isSick ? nil : .destructive) {
                Task { await toggleSick() }
            }
        }
        .sheet(isPresented: $pickDay, onDismiss: {
            if let p = pendingEdit { pendingEdit = nil; editing = p }
        }) {
            NavigationStack {
                ThemedForm {
                    DatePicker("Dato", selection: $pickedDate, in: Calendar.week.startOfDay(for: .now)...,
                               displayedComponents: .date)
                        .datePickerStyle(.graphical)
                }
                .navigationTitle("Vælg dag")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuller") { pickDay = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fortsæt") { pendingEdit = PlanEdit(plan: oneDayPlan(for: pickedDate), oneDay: true); pickDay = false }
                    }
                }
            }
            .presentationDetents([.large])
        }
        .sheet(item: $editing) { edit in
            DayPlanEditor(child: child, plan: edit.plan, oneDay: edit.oneDay) { saved in
                editing = nil
                if saved {
                    message = String(localized: "Tider gemt.")
                    Task { await reload() }
                }
            }
        }
        .sheet(isPresented: $showVacation) {
            VacationForm(child: child) { saved in
                showVacation = false
                if saved {
                    message = String(localized: "Ferie/fri er meldt.")
                    Task { await data.presence.refresh() }
                }
            }
        }
    }

    /// Upcoming dates that have their own times (not the fixed week).
    private var oneOffs: [DayPlan] {
        let today = Calendar.week.startOfDay(for: .now)
        return (plans?.value ?? []).filter { !$0.repeats && !$0.isOnVacation && $0.date >= today && $0.childId == child.id }
            .sorted { $0.date < $1.date }
    }

    /// Starts from what that date has now: its own times, else the fixed week's times for that weekday.
    private func oneDayPlan(for date: Date) -> DayPlan {
        let day = Calendar.week.startOfDay(for: date)
        let all = plans?.value ?? []
        if let own = all.first(where: { !$0.repeats && !$0.isOnVacation && Calendar.week.isDate($0.date, inSameDayAs: day) }) {
            return own
        }
        let wd = Calendar.week.component(.weekday, from: day)
        let weekly = all.last { $0.repeats && !$0.isOnVacation && Calendar.week.component(.weekday, from: $0.date) == wd }
        return DayPlan(templateId: nil, childId: child.id, date: day, entry: weekly?.entry, exit: weekly?.exit,
                       kind: weekly?.kind ?? .pickedUpBy, exitWith: weekly?.exitWith, comment: nil,
                       isOnVacation: false, repeats: false)
    }

    /// This week and next, so every weekday has an upcoming date.
    private func loadable() -> Loadable<[DayPlan]> {
        let start = Week.start(of: .now)
        let id = child.id
        return Loadable(key: "plans-\(id)-fixed-\(Week.dayKey(.now))") {
            let end = Calendar.week.date(byAdding: .day, value: 13, to: start)!
            return try await AulaAPI.shared.dayPlans(childIds: [id], from: start, to: end)
        }
    }

    private func reload() async {
        let l = loadable()
        plans = l
        await l.refresh()
    }

    private func toggleSick() async {
        busy = true
        defer { busy = false }
        do {
            try await AulaAPI.shared.setSick(childIds: [child.id], sick: !isSick)
            message = isSick ? String(localized: "Sygemelding fjernet.") : "\(child.firstName) er meldt syg."
            await data.presence.refresh()
        } catch {
            message = String(localized: "Ikke gemt: \(error.localizedDescription)")
        }
    }
}

/// What the editor changes: the fixed week for that weekday, or only that date.
struct PlanEdit: Identifiable {
    var plan: DayPlan
    let oneDay: Bool
    var id: String { plan.id + (oneDay ? "-day" : "-week") }
}

struct OneDayRow: View {
    let plan: DayPlan

    var body: some View {
        HStack {
            Text(plan.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).capitalized)
                .font(.subheadline.weight(.semibold))
                .frame(width: 110, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(plan.entry ?? "–") – \(plan.exit ?? "–")").font(.subheadline.monospacedDigit())
                if let who = plan.exitWith ?? plan.kind?.label {
                    Text(who).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

/// One weekday of the fixed week: its times (from Aula's weekly template) and the next date they apply.
struct WeekdayPlan: Identifiable {
    let next: Date
    let plan: DayPlan?
    /// A one-off day coming up that differs from the weekly times (e.g. ferie/fri).
    let exception: DayPlan?
    var id: Date { next }

    /// Monday–Friday, each with its next date from today (today included).
    static func week(_ plans: [DayPlan], childId: Int, today: Date = .now) -> [WeekdayPlan] {
        let cal = Calendar.week
        let todayStart = cal.startOfDay(for: today)
        return Week.days(of: Week.start(of: today)).prefix(5).map { thisWeek in
            let next = thisWeek < todayStart ? cal.date(byAdding: .day, value: 7, to: thisWeek)! : thisWeek
            let wd = cal.component(.weekday, from: thisWeek)
            let same = plans.filter { $0.childId == childId && cal.component(.weekday, from: $0.date) == wd }
            let weekly = same.first { $0.repeats && !$0.isOnVacation && cal.isDate($0.date, inSameDayAs: next) }
                ?? same.last { $0.repeats && !$0.isOnVacation }
            let base = weekly ?? same.first { !$0.isOnVacation && cal.isDate($0.date, inSameDayAs: next) }
                ?? same.last { !$0.isOnVacation }
            let plan = base.map {
                DayPlan(templateId: $0.templateId, childId: $0.childId, date: next, entry: $0.entry, exit: $0.exit,
                        kind: $0.kind, exitWith: $0.exitWith, comment: $0.comment, isOnVacation: false, repeats: $0.repeats)
            }
            let exception = same.first { p in
                p.date >= todayStart && (p.isOnVacation || (!p.repeats && weekly != nil
                    && (p.entry != weekly?.entry || p.exit != weekly?.exit)))
            }
            return WeekdayPlan(next: next, plan: plan, exception: exception)
        }
    }
}

struct WeekdayPlanRow: View {
    let item: WeekdayPlan

    var body: some View {
        HStack {
            Text(item.next.formatted(.dateTime.weekday(.wide)).capitalized)
                .font(.subheadline.weight(.semibold))
                .frame(width: 90, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                if let p = item.plan {
                    Text("\(p.entry ?? "–") – \(p.exit ?? "–")").font(.subheadline.monospacedDigit())
                    if let who = p.exitWith ?? p.kind?.label {
                        Text(who).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                } else {
                    Text("Ingen tider").foregroundStyle(.secondary)
                }
                if let e = item.exception {
                    let day = e.date.formatted(.dateTime.day().month(.abbreviated))
                    Label(e.isOnVacation ? String(localized: "Ferie/fri \(day)")
                                         : String(localized: "Kun \(day): \(e.entry ?? "–")–\(e.exit ?? "–")"),
                          systemImage: e.isOnVacation ? "sun.max.fill" : "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

struct DayPlanEditor: View {
    let child: Child
    @State var plan: DayPlan
    /// Only this date (the fixed week stays as it is).
    var oneDay = false
    let done: (Bool) -> Void

    @State private var entry = Date()
    @State private var exit = Date()
    @State private var names: [String] = []
    @State private var saving = false
    @State private var error: String?
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section(oneDay ? plan.date.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized
                               : String(localized: "Hver \(weekdayName)")) {
                    DatePicker("Afleveres", selection: $entry, displayedComponents: .hourAndMinute)
                    DatePicker("Hentes", selection: $exit, displayedComponents: .hourAndMinute)
                    Picker("Hvordan", selection: Binding(get: { plan.kind ?? .pickedUpBy }, set: { plan.kind = $0 })) {
                        ForEach(PickupKind.allCases) { Text($0.label).tag($0) }
                    }
                    if (plan.kind ?? .pickedUpBy).needsName {
                        if !names.isEmpty {
                            Picker("Hvem", selection: Binding(get: { plan.exitWith ?? "" }, set: { plan.exitWith = $0 })) {
                                Text("Vælg").tag("")
                                ForEach(names, id: \.self) { Text($0).tag($0) }
                                if let w = plan.exitWith, !w.isEmpty, !names.contains(w) { Text(w).tag(w) }
                            }
                        }
                        TextField("Navn (fx Mor)", text: Binding(get: { plan.exitWith ?? "" }, set: { plan.exitWith = $0 }))
                    }
                }
                Section("Bemærkning") {
                    TextField("Valgfri", text: Binding(get: { plan.comment ?? "" }, set: { plan.comment = $0 }), axis: .vertical)
                }
                Section {
                    if !oneDay, plan.repeats, plan.templateId != nil {
                        Button("Fjern tiderne for \(weekdayName)", role: .destructive) { confirmStop = true }
                    }
                } footer: {
                    Text(oneDay
                         ? String(localized: "Gælder kun \(plan.date.formatted(.dateTime.day().month(.wide))). Den faste uge er uændret.")
                         : String(localized: "Gælder hver \(weekdayName) fra \(plan.date.formatted(.dateTime.day().month(.wide)))."))
                }
                .confirmationDialog("Fjern tiderne for \(weekdayName)?", isPresented: $confirmStop, titleVisibility: .visible) {
                    Button("Fjern", role: .destructive) { Task { await stopRepeating() } }
                } message: { Text("Fra \(plan.date.formatted(.dateTime.day().month(.wide))). Tidligere uger beholder deres tider.") }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(child.firstName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { done(false) } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Gem") { Task { await save() } } }
                }
            }
            .task {
                entry = Self.time(plan.entry ?? "08:00", on: plan.date)
                exit = Self.time(plan.exit ?? "16:00", on: plan.date)
                names = (try? await AulaAPI.shared.pickupNames(childId: child.id)) ?? []
            }
        }
    }

    private var weekdayName: String { plan.date.formatted(.dateTime.weekday(.wide)) }

    private func save() async {
        if (plan.kind ?? .pickedUpBy).needsName, (plan.exitWith ?? "").isEmpty {
            error = String(localized: "Vælg hvem der henter.")
            return
        }
        guard exit > entry else { error = String(localized: "Hentetid skal være efter afleveringstid."); return }
        saving = true
        defer { saving = false }
        plan.entry = Self.hhmm(entry)
        plan.exit = Self.hhmm(exit)
        do {
            try await AulaAPI.shared.savePlan(plan, onlyThisDay: oneDay)
            done(true)
        } catch {
            self.error = String(localized: "Ikke gemt: \(error.localizedDescription)")
        }
    }

    private func stopRepeating() async {
        guard let id = plan.templateId else { return }
        saving = true
        defer { saving = false }
        do {
            try await AulaAPI.shared.deleteRepeatingPlan(templateId: id, from: plan.date)
            done(true)
        } catch {
            self.error = String(localized: "Ikke ændret: \(error.localizedDescription)")
        }
    }

    static func time(_ hhmm: String, on day: Date) -> Date {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        return Calendar.week.date(bySettingHour: parts.first ?? 8, minute: parts.count > 1 ? parts[1] : 0,
                                  second: 0, of: day) ?? day
    }

    static func hhmm(_ d: Date) -> String {
        let c = Calendar.week.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

struct VacationForm: View {
    let child: Child
    let done: (Bool) -> Void
    @Environment(AppModel.self) private var app

    @State private var from = Calendar.week.startOfDay(for: .now)
    @State private var to = Calendar.week.startOfDay(for: .now)
    @State private var comment = ""
    @State private var allChildren = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    DatePicker("Fra", selection: $from, in: Calendar.week.startOfDay(for: .now)..., displayedComponents: .date)
                    DatePicker("Til", selection: $to, in: from..., displayedComponents: .date)
                    if app.children.count > 1 {
                        Toggle("Gælder alle børn", isOn: $allChildren)
                    }
                }
                Section("Besked til institutionen") {
                    TextField("Fx Vi er i sommerhus", text: $comment, axis: .vertical)
                    Text("\(comment.count)/250").font(.caption).foregroundStyle(.secondary)
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("Ferie/fri")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: from) { _, new in if to < new { to = new } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuller") { done(false) } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Meld") { Task { await save() } } }
                }
            }
        }
    }

    private func save() async {
        guard comment.count <= 250 else { error = String(localized: "Højst 250 tegn."); return }
        saving = true
        defer { saving = false }
        let ids = allChildren ? app.children.map(\.id) : [child.id]
        do {
            try await AulaAPI.shared.addVacation(childIds: ids, from: from, to: to, comment: comment)
            done(true)
        } catch {
            self.error = String(localized: "Ikke gemt: \(error.localizedDescription)")
        }
    }
}

/// Big tappable action used for quick Komme/Gå actions.
struct ActionTile: View {
    let title: String
    let systemImage: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: systemImage).font(.title2).foregroundStyle(color)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .padding(14)
            .background(Color.card,
                        in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
