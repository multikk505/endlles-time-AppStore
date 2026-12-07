import SwiftUI
import UIKit

// MARK: - Store

final class UsageStore: ObservableObject {
    @Published private(set) var now = Date()
    @Published private(set) var activeSeconds: TimeInterval = 0
    @Published private(set) var installDate: Date
    @Published private(set) var dailyAppSeconds: [String: Double] = [:]
    @Published private(set) var deviceMinutes: [String: Int] = [:]
    @Published private(set) var deviceGoalMinutes: Int

    private let defaults: UserDefaults
    private var sessionStart: Date?
    private var timer: Timer?
    private var ticks = 0

    private enum Key {
        static let install = "czasUzycia.installDate"
        static let active = "czasUzycia.activeSeconds"
        static let daily = "czasUzycia.dailyAppSeconds"
        static let device = "czasUzycia.deviceMinutes"
        static let goal = "czasUzycia.deviceGoalMinutes"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.object(forKey: Key.install) as? Date {
            installDate = saved
        } else {
            let now = Date()
            installDate = now
            defaults.set(now, forKey: Key.install)
        }
        activeSeconds = defaults.double(forKey: Key.active)
        deviceGoalMinutes = defaults.object(forKey: Key.goal) as? Int ?? 240
        if let data = defaults.data(forKey: Key.daily),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: data) {
            dailyAppSeconds = decoded
        }
        if let data = defaults.data(forKey: Key.device),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            deviceMinutes = decoded
        }
    }

    // MARK: Liczniki automatyczne

    var totalSeconds: TimeInterval {
        now.timeIntervalSince(installDate)
    }

    var runningActiveSeconds: TimeInterval {
        activeSeconds + (sessionStart.map { now.timeIntervalSince($0) } ?? 0)
    }

    var daysSinceInstall: TimeInterval {
        max(1, totalSeconds / 86_400)
    }

    var appAvgPerDay: TimeInterval {
        activeSeconds / daysSinceInstall
    }

    func resume() {
        if sessionStart == nil {
            sessionStart = Date()
        }
        now = Date()
        startTimer()
    }

    func pause() {
        if let start = sessionStart {
            let interval = Date().timeIntervalSince(start)
            activeSeconds += interval
            addAppSeconds(interval, from: start)
            sessionStart = nil
        }
        timer?.invalidate()
        timer = nil
        persist()
    }

    func resetAll() {
        pause()
        activeSeconds = 0
        installDate = Date()
        dailyAppSeconds = [:]
        deviceMinutes = [:]
        deviceGoalMinutes = 240
        persist()
        objectWillChange.send()
    }

    private func startTimer() {
        timer?.invalidate()
        ticks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.now = Date()
            self.ticks += 1
            if self.ticks >= 30 {
                self.ticks = 0
                self.checkpoint()
            }
        }
    }

    private func checkpoint() {
        guard let start = sessionStart else { return }
        let interval = Date().timeIntervalSince(start)
        activeSeconds += interval
        addAppSeconds(interval, from: start)
        sessionStart = Date()
        persist()
    }

    private func addAppSeconds(_ seconds: TimeInterval, from start: Date) {
        let calendar = Calendar.current
        var remaining = seconds
        var cursor = start
        while remaining > 0 {
            guard let endOfDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cursor)) else { break }
            let slice = min(remaining, endOfDay.timeIntervalSince(cursor))
            dailyAppSeconds[dayKey(cursor), default: 0] += slice
            remaining -= slice
            cursor = endOfDay
        }
        if let data = try? JSONEncoder().encode(dailyAppSeconds) {
            defaults.set(data, forKey: Key.daily)
        }
    }

    private func persist() {
        defaults.set(activeSeconds, forKey: Key.active)
        defaults.set(installDate, forKey: Key.install)
        if let data = try? JSONEncoder().encode(dailyAppSeconds) {
            defaults.set(data, forKey: Key.daily)
        }
    }

    // MARK: Dziennik urządzenia (ręczne wpisy)

    func setDeviceMinutes(_ minutes: Int, for date: Date = Date()) {
        deviceMinutes[dayKey(date)] = max(0, minutes)
        persistDevice()
    }

    func bumpDeviceMinutes(_ delta: Int, for key: String) {
        let current = deviceMinutes[key] ?? 0
        deviceMinutes[key] = max(0, current + delta)
        persistDevice()
    }

    func setDeviceGoal(_ minutes: Int) {
        deviceGoalMinutes = max(15, minutes)
        defaults.set(deviceGoalMinutes, forKey: Key.goal)
    }

    private func persistDevice() {
        if let data = try? JSONEncoder().encode(deviceMinutes) {
            defaults.set(data, forKey: Key.device)
        }
    }

    // MARK: Statystyki

    var totalDeviceMinutes: Int {
        deviceMinutes.values.reduce(0, +)
    }

    var deviceLoggedDays: Int {
        deviceMinutes.count
    }

    var avgDeviceMinutes: Int {
        deviceLoggedDays == 0 ? 0 : totalDeviceMinutes / deviceLoggedDays
    }

    func deviceMinutes(on date: Date) -> Int {
        deviceMinutes[dayKey(date)] ?? 0
    }

    var deviceBestDay: (key: String, minutes: Int)? {
        guard let best = deviceMinutes.max(by: { $0.value < $1.value }) else { return nil }
        return (best.key, best.value)
    }

    func lastNDays(_ n: Int, from date: Date = Date()) -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: date)
        return (0..<n).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    func deviceSeries(_ n: Int) -> [(date: Date, value: Double)] {
        lastNDays(n).map { ($0, Double(deviceMinutes(on: $0))) }
    }

    func appSeries(_ n: Int) -> [(date: Date, value: Double)] {
        lastNDays(n).map { ($0, dailyAppSeconds[dayKey($0)] ?? 0) }
    }

    var last7DeviceMinutes: Int {
        lastNDays(7).reduce(0) { $0 + deviceMinutes(on: $1) }
    }

    var last7AppSeconds: TimeInterval {
        lastNDays(7).reduce(0) { $0 + (dailyAppSeconds[dayKey($1)] ?? 0) }
    }

    var appBestDay: (key: String, seconds: TimeInterval)? {
        guard let best = dailyAppSeconds.max(by: { $0.value < $1.value }) else { return nil }
        return (best.key, best.value)
    }

    static let milestones: [TimeInterval] = [
        3_600, 21_600, 86_400, 360_000, 1_800_000, 3_600_000, 18_000_000, 36_000_000
    ]

    var milestoneProgress: (next: TimeInterval, fraction: Double, prev: TimeInterval)? {
        let current = runningActiveSeconds
        guard let next = Self.milestones.first(where: { $0 > current }) else { return nil }
        let prevIndex = Self.milestones.firstIndex(of: next).flatMap { $0 > 0 ? Self.milestones[$0 - 1] : nil } ?? 0
        let fraction = min(1, max(0, (current - prevIndex) / (next - prevIndex)))
        return (next, fraction, prevIndex)
    }

    func summaryText() -> String {
        var lines: [String] = []
        lines.append("Raport — Czas użycia (\(dayKey(now)))")
        lines.append("")
        lines.append("Aplikacja (automatycznie):")
        lines.append("• Łącznie: \(longDescription(calendarParts(from: installDate.addingTimeInterval(-activeSeconds), to: installDate)))")
        lines.append("• Średnio dziennie: \(formatShort(runningActiveSeconds / daysSinceInstall))")
        lines.append("• Ostatnie 7 dni: \(formatShort(last7AppSeconds))")
        lines.append("")
        lines.append("Urządzenie (wpisy ręczne):")
        lines.append("• Suma: \(totalDeviceMinutes) min (\(formatShort(Double(totalDeviceMinutes) * 60)))")
        lines.append("• Dni z wpisami: \(deviceLoggedDays)")
        lines.append("• Średnio: \(avgDeviceMinutes) min/dzień")
        lines.append("• Ostatnie 7 dni: \(last7DeviceMinutes) min")
        if let best = deviceBestDay {
            lines.append("• Rekord: \(best.minutes) min (\(best.key))")
        }
        return lines.joined(separator: "\n")
    }

    private func formatShort(_ interval: TimeInterval) -> String {
        let p = calendarParts(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: interval))
        if p.years > 0 { return "\(p.years) lat, \(p.months) mies., \(p.days) dni" }
        if p.months > 0 { return "\(p.months) mies., \(p.days) dni" }
        if p.days > 0 { return String(format: "%d dni %02d:%02d", p.days, p.hours, p.minutes) }
        if p.hours > 0 { return String(format: "%d godz. %02d min", p.hours, p.minutes) }
        return String(format: "%d min", p.minutes)
    }
}

// MARK: - Pomocnicze

let dayKeyFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f
}()

let weekdayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "EEEEE"
    f.locale = Locale(identifier: "pl_PL")
    return f
}()

let prettyDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "d MMM yyyy"
    f.locale = Locale(identifier: "pl_PL")
    return f
}()

func dayKey(_ date: Date) -> String {
    dayKeyFormatter.string(from: date)
}

func dateFromKey(_ key: String) -> Date? {
    dayKeyFormatter.date(from: key)
}

struct DurationParts {
    var years = 0
    var months = 0
    var weeks = 0
    var days = 0
    var hours = 0
    var minutes = 0
    var seconds = 0
}

func calendarParts(from start: Date, to end: Date) -> DurationParts {
    let calendar = Calendar.current
    let safeEnd = end < start ? start : end
    let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: start, to: safeEnd)
    var p = DurationParts()
    p.years = c.year ?? 0
    p.months = c.month ?? 0
    let d = c.day ?? 0
    p.weeks = d / 7
    p.days = d % 7
    p.hours = c.hour ?? 0
    p.minutes = c.minute ?? 0
    p.seconds = c.second ?? 0
    return p
}

func cumulativeTotals(_ interval: TimeInterval) -> (years: Int, months: Int, weeks: Int, days: Int, hours: Int, minutes: Int, seconds: Int) {
    let s = Int(max(0, interval))
    return (
        years: Int(Double(s) / 31_557_600),
        months: Int(Double(s) / 2_629_800),
        weeks: s / 604_800,
        days: s / 86_400,
        hours: s / 3_600,
        minutes: s / 60,
        seconds: s
    )
}

func polishPlural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
    if n == 1 { return one }
    let last = n % 10
    let lastTwo = n % 100
    if last >= 2 && last <= 4 && !(lastTwo >= 12 && lastTwo <= 14) { return few }
    return many
}

func longDescription(_ p: DurationParts) -> String {
    var items: [String] = []
    if p.years > 0 { items.append("\(p.years) \(polishPlural(p.years, "rok", "lata", "lat"))") }
    if p.months > 0 { items.append("\(p.months) \(polishPlural(p.months, "miesiąc", "miesiące", "miesięcy"))") }
    if p.weeks > 0 { items.append("\(p.weeks) \(polishPlural(p.weeks, "tydzień", "tygodnie", "tygodni"))") }
    if p.days > 0 { items.append("\(p.days) \(polishPlural(p.days, "dzień", "dni", "dni"))") }
    items.append(String(format: "%02d:%02d:%02d", p.hours, p.minutes, p.seconds))
    return items.joined(separator: ", ")
}

// MARK: - Widoki wspólne

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color(UIColor.secondarySystemBackground))
            )
    }
}

extension View {
    func card() -> some View {
        modifier(CardBackground())
    }
}

struct TotalCell: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            Text("\(value)")
                .font(.title3.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

struct TotalsGrid: View {
    let interval: TimeInterval

    var body: some View {
        let t = cumulativeTotals(interval)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
            TotalCell(value: t.years, label: "Lat łącznie")
            TotalCell(value: t.months, label: "Miesięcy łącznie")
            TotalCell(value: t.weeks, label: "Tygodni łącznie")
            TotalCell(value: t.days, label: "Dni łącznie")
            TotalCell(value: t.hours, label: "Godzin łącznie")
            TotalCell(value: t.minutes, label: "Minut łącznie")
            TotalCell(value: t.seconds, label: "Sekund łącznie")
        }
    }
}

struct UsageCard: View {
    let title: String
    let icon: String
    let interval: TimeInterval
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
            Text(longDescription(calendarParts(from: Date().addingTimeInterval(-interval), to: Date())))
                .font(.title2.monospacedDigit().weight(.bold))
                .minimumScaleFactor(0.5)
                .lineLimit(2)
            TotalsGrid(interval: interval)
            Text(note)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .card()
    }
}

struct MiniBarChart: View {
    let values: [Double]
    let labels: [String]
    var valueFormat: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let maxV = max(values.max() ?? 1, 1)
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(values.indices, id: \.self) { i in
                        VStack(spacing: 2) {
                            Spacer(minLength: 0)
                            if values[i] > 0 {
                                Text(valueFormat(values[i]))
                                    .font(.system(size: 8))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.5)
                            }
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.accentColor.opacity(0.8))
                                .frame(height: max(3, geo.size.height * CGFloat(values[i] / maxV)))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 120)
            HStack(spacing: 4) {
                ForEach(labels.indices, id: \.self) { i in
                    Text(labels[i])
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

struct QuickStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

struct QuickStatRow: View {
    let stats: [(label: String, value: String)]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(stats.indices, id: \.self) { i in
                QuickStat(label: stats[i].label, value: stats[i].value)
            }
        }
    }
}

// MARK: - Zakładka 1: Liczniki

struct CountersTab: View {
    @EnvironmentObject var store: UsageStore
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                UsageCard(
                    title: "Od pierwszego uruchomienia",
                    icon: "clock.badge.checkmark",
                    interval: store.totalSeconds,
                    note: "Licznik działa w nieskończoność od pierwszego uruchomienia aplikacji i zapisuje się w pamięci urządzenia."
                )
                UsageCard(
                    title: "Aktywne używanie tej aplikacji",
                    icon: "hand.tap",
                    interval: store.runningActiveSeconds,
                    note: "Liczony jest tylko czas, gdy aplikacja jest widoczna na ekranie."
                )
                milestoneCard
                infoCard
            }
            .padding()
        }
        .navigationTitle("Liczniki")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Reset") { confirmReset = true }
            }
        }
        .confirmationDialog("Zresetować wszystkie dane?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Resetuj wszystko", role: .destructive) { store.resetAll() }
        } message: {
            Text("Usunie to liczniki, dziennik urządzenia i historię. Tej operacji nie można cofnąć.")
        }
    }

    private var milestoneCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Następny kamień milowy", systemImage: "flag.checkered")
                .font(.headline)
            if let m = store.milestoneProgress {
                ProgressView(value: m.fraction)
                    .progressViewStyle(.linear)
                Text("\(formatMilestone(m.prev)) → \(formatMilestone(m.next))")
                    .font(.footnote.monospacedDigit())
                    .foregroundColor(.secondary)
            } else {
                Text("Osiągnąłeś wszystkie kamienie milowe. Niesamowite!")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .card()
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("O pozostałych aplikacjach", systemImage: "info.circle")
                .font(.headline)
            Text("iOS nie pozwala zwykłej aplikacji śledzić innych aplikacji. Pełne statystyki całego urządzenia wymagają frameworka Screen Time (Xcode na Macu + uprawnienie Apple). Do tego służy zakładka Dziennik — wpisuj tam sumę z Ustawień → Czas przed ekranem.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .card()
    }

    private func formatMilestone(_ seconds: TimeInterval) -> String {
        if seconds >= 86_400 {
            return String(format: "%.0f dni", seconds / 86_400)
        } else if seconds >= 3_600 {
            return String(format: "%.0f h", seconds / 3_600)
        }
        return String(format: "%.0f min", seconds / 60)
    }
}

// MARK: - Zakładka 2: Dziennik urządzenia

struct DiaryTab: View {
    @EnvironmentObject var store: UsageStore
    @State private var minutesText = ""
    @State private var showSaved = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                todayCard
                goalCard
                chartCard
                statsCard
                historyCard
            }
            .padding()
        }
        .navigationTitle("Dziennik urządzenia")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if minutesText.isEmpty {
                minutesText = "\(store.deviceMinutes(on: Date()))"
            }
        }
        .alert("Zapisano ✓", isPresented: $showSaved) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Wpis na dziś został zaktualizowany.")
        }
    }

    private var todayCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Dzisiejszy czas przed ekranem", systemImage: "iphone.gen3")
                .font(.headline)
            Text("Odczytaj wartość z Ustawienia → Czas przed ekranem i wpisz liczbę minut.")
                .font(.footnote)
                .foregroundColor(.secondary)
            HStack(spacing: 12) {
                TextField("minuty", text: $minutesText)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 120)
                Button {
                    saveToday()
                } label: {
                    Label("Zapisz", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .card()
    }

    private var goalCard: some View {
        let today = store.deviceMinutes(on: Date())
        let goal = store.deviceGoalMinutes
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Dzienny cel", systemImage: "target")
                    .font(.headline)
                Spacer()
                Stepper("\(goal) min", onIncrement: {
                    store.setDeviceGoal(goal + 15)
                }, onDecrement: {
                    store.setDeviceGoal(max(15, goal - 15))
                })
                .font(.subheadline.monospacedDigit())
            }
            ProgressView(value: Double(min(today, goal)), total: Double(goal))
                .progressViewStyle(.linear)
            Text("Dziś: \(today) min z \(goal) min celu")
                .font(.footnote)
                .foregroundColor(today > goal ? Color.orange : .secondary)
        }
        .card()
    }

    private var chartCard: some View {
        let series = store.deviceSeries(14)
        return VStack(alignment: .leading, spacing: 10) {
            Label("Ostatnie 14 dni (minuty)", systemImage: "chart.bar")
                .font(.headline)
            MiniBarChart(
                values: series.map { $0.value },
                labels: series.map { weekdayFormatter.string(from: $0.date) },
                valueFormat: { String(Int($0)) }
            )
        }
        .card()
    }

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Podsumowanie", systemImage: "sum")
                .font(.headline)
            TotalsGrid(interval: Double(store.totalDeviceMinutes) * 60)
            QuickStatRow(stats: [
                ("średnio / dzień", "\(store.avgDeviceMinutes) min"),
                ("ostatnie 7 dni", "\(store.last7DeviceMinutes) min"),
                ("rekord", store.deviceBestDay.map { "\($0.minutes) min" } ?? "—")
            ])
        }
        .card()
    }

    private var historyCard: some View {
        let entries = store.deviceMinutes.sorted { $0.key > $1.key }.prefix(30)
        return VStack(alignment: .leading, spacing: 8) {
            Label("Historia (ostatnie 30 wpisów)", systemImage: "clock.arrow.circlepath")
                .font(.headline)
            if entries.isEmpty {
                Text("Brak wpisów. Zapisz pierwszy dzień powyżej.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(entries), id: \.key) { entry in
                    HStack {
                        Text(dateFromKey(entry.key).map { prettyDateFormatter.string(from: $0) } ?? entry.key)
                            .font(.subheadline)
                        Spacer()
                        Button {
                            store.bumpDeviceMinutes(-15, for: entry.key)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        Text("\(entry.value) min")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .frame(minWidth: 70)
                        Button {
                            store.bumpDeviceMinutes(15, for: entry.key)
                        } label: {
                            Image(systemName: "plus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                    }
                    Divider()
                }
            }
        }
        .card()
    }

    private func saveToday() {
        let minutes = Int(minutesText.trimmingCharacters(in: .whitespaces)) ?? 0
        store.setDeviceMinutes(minutes)
        showSaved = true
    }
}

// MARK: - Zakładka 3: Statystyki aplikacji

struct StatsTab: View {
    @EnvironmentObject var store: UsageStore
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Aplikacja — suma aktywna", systemImage: "timer")
                        .font(.headline)
                    TotalsGrid(interval: store.runningActiveSeconds)
                }
                .card()
                chartCard
                quickStatsCard
                copyCard
            }
            .padding()
        }
        .navigationTitle("Statystyki")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Skopiowano ✓", isPresented: $copied) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Podsumowanie znajduje się teraz w schowku.")
        }
    }

    private var chartCard: some View {
        let series = store.appSeries(14)
        return VStack(alignment: .leading, spacing: 10) {
            Label("Ostatnie 14 dni (godziny)", systemImage: "chart.bar")
                .font(.headline)
            MiniBarChart(
                values: series.map { $0.value / 3_600 },
                labels: series.map { weekdayFormatter.string(from: $0.date) },
                valueFormat: { String(format: "%.1f", $0) }
            )
        }
        .card()
    }

    private var quickStatsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Podsumowanie", systemImage: "sum")
                .font(.headline)
            QuickStatRow(stats: [
                ("średnio / dzień", formatShort(store.appAvgPerDay)),
                ("ostatnie 7 dni", formatShort(store.last7AppSeconds)),
                ("rekord", store.appBestDay.map { formatShort($0.seconds) } ?? "—")
            ])
        }
        .card()
    }

    private var copyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Udostępnij", systemImage: "doc.on.doc")
                .font(.headline)
            Button {
                UIPasteboard.general.string = store.summaryText()
                copied = true
            } label: {
                Label("Kopiuj podsumowanie", systemImage: "doc.on.doc.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .card()
    }

    private func formatShort(_ interval: TimeInterval) -> String {
        let p = calendarParts(from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: interval))
        if p.days > 0 { return String(format: "%d d %02d:%02d", p.days, p.hours, p.minutes) }
        if p.hours > 0 { return String(format: "%d h %02d min", p.hours, p.minutes) }
        return String(format: "%d min", p.minutes)
    }
}

// MARK: - Root

struct ContentView: View {
    @StateObject private var store = UsageStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            NavigationView {
                CountersTab()
            }
            .navigationViewStyle(.stack)
            .tabItem {
                Label("Liczniki", systemImage: "timer")
            }

            NavigationView {
                DiaryTab()
            }
            .navigationViewStyle(.stack)
            .tabItem {
                Label("Dziennik", systemImage: "square.and.pencil")
            }

            NavigationView {
                StatsTab()
            }
            .navigationViewStyle(.stack)
            .tabItem {
                Label("Statystyki", systemImage: "chart.bar")
            }
        }
        .environmentObject(store)
        .onAppear { store.resume() }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                store.resume()
            } else {
                store.pause()
            }
        }
    }
}
