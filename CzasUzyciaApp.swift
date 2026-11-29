import SwiftUI

@main
struct CzasUzyciaApp: App {
    @StateObject private var store = UsageStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                store.resume()
            default:
                store.pause()
            }
        }
    }
}

final class UsageStore: ObservableObject {
    @Published private(set) var now = Date()
    @Published private(set) var activeSeconds: TimeInterval = 0
    @Published private(set) var installDate: Date

    private let defaults: UserDefaults
    private var sessionStart: Date?
    private var timer: Timer?
    private var ticks = 0

    private enum Key {
        static let install = "czasUzycia.installDate"
        static let active = "czasUzycia.activeSeconds"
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
    }

    var totalSeconds: TimeInterval {
        now.timeIntervalSince(installDate)
    }

    var runningActiveSeconds: TimeInterval {
        activeSeconds + (sessionStart.map { now.timeIntervalSince($0) } ?? 0)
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
            activeSeconds += Date().timeIntervalSince(start)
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
        persist()
        objectWillChange.send()
    }

    private func startTimer() {
        timer?.invalidate()
        ticks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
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
        activeSeconds += Date().timeIntervalSince(start)
        sessionStart = Date()
        persist()
    }

    private func persist() {
        defaults.set(activeSeconds, forKey: Key.active)
        defaults.set(installDate, forKey: Key.install)
    }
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
                .foregroundStyle(.secondary)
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
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct ContentView: View {
    @EnvironmentObject var store: UsageStore
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    UsageCard(
                        title: "Od pierwszego uruchomienia",
                        icon: "clock.badge.checkmark",
                        interval: store.totalSeconds,
                        note: "Licznik działa w nieskończoność od momentu pierwszego uruchomienia aplikacji i zapisuje się w pamięci urządzenia."
                    )
                    UsageCard(
                        title: "Aktywne używanie tej aplikacji",
                        icon: "hand.tap",
                        interval: store.runningActiveSeconds,
                        note: "Liczony jest tylko czas, gdy aplikacja jest widoczna na ekranie. Czas w tle nie jest doliczany."
                    )
                    VStack(alignment: .leading, spacing: 8) {
                        Label("O pozostałych aplikacjach", systemImage: "info.circle")
                            .font(.headline)
                        Text("iOS nie pozwala zwykłej aplikacji śledzić innych aplikacji. Pełne statystyki całego urządzenia (każda aplikacja osobno) są dostępne wyłącznie przez framework Screen Time (DeviceActivity i FamilyControls) i wymagają specjalnego uprawnienia przyznawanego przez Apple.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
                }
                .padding()
            }
            .navigationTitle("Czas użycia")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Reset") { confirmReset = true }
            }
            .confirmationDialog("Zresetować wszystkie liczniki?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Resetuj", role: .destructive) { store.resetAll() }
            } message: {
                Text("Liczniki zaczną liczyć od nowa. Tej operacji nie można cofnąć.")
            }
        }
        .onAppear { store.resume() }
    }
}

#Preview {
    ContentView()
        .environmentObject(UsageStore())
}
