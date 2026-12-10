import CaptureLensKit
import Charts
import SwiftUI

/// Settings › Activity's habit reports, worked out from the same daily counts as the main
/// graph: a square for every day, the captures adding up, and the average for each weekday.
struct ActivityDays {
    let calendar: Calendar
    /// The days shown, oldest first, ending today.
    let days: [Date]
    /// Captures on each day (start of day → count); quiet days are missing.
    let counts: [Date: Int]
    /// The first day counting had begun in this period, so the averages leave out the days
    /// before SnagAnything was in use.
    let firstCounted: Date

    init(counts raw: [Date: Int], firstDay: Date?, range: StatsRange, today: Date, calendar: Calendar = .current) {
        self.calendar = calendar
        let end = calendar.startOfDay(for: today)
        days = (0..<range.days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: end) }
        var counts: [Date: Int] = [:]
        for (date, count) in raw { counts[calendar.startOfDay(for: date), default: 0] += count }
        self.counts = counts
        let start = days.first ?? end
        firstCounted = min(max(start, firstDay.map { calendar.startOfDay(for: $0) } ?? start), end)
    }

    func count(_ day: Date) -> Int { counts[day] ?? 0 }

    var counted: [Date] { days.filter { $0 >= firstCounted } }
    var activeDays: Int { days.filter { count($0) > 0 }.count }
    var total: Int { days.reduce(0) { $0 + count($1) } }
    var best: (day: Date, count: Int)? {
        days.map { ($0, count($0)) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 || ($0.1 == $1.1 && $0.0 > $1.0) }
    }

    var perActiveDay: Int { activeDays == 0 ? 0 : Int((Double(total) / Double(activeDays)).rounded()) }

    /// The longest run of days in a row with a capture.
    var longestStreak: Int {
        var best = 0, run = 0
        for day in days {
            run = count(day) > 0 ? run + 1 : 0
            best = max(best, run)
        }
        return best
    }

    /// The running total at the end of each day.
    var cumulative: [(day: Date, total: Int)] {
        var sum = 0
        return counted.map { sum += count($0); return ($0, sum) }
    }

    /// Weekdays (1 = Sunday) in the calendar's order, each with its average per day,
    /// quiet days included.
    var weekdays: [(weekday: Int, average: Double)] {
        var totals: [Int: Int] = [:], seen: [Int: Int] = [:]
        for day in counted {
            let weekday = calendar.component(.weekday, from: day)
            totals[weekday, default: 0] += count(day)
            seen[weekday, default: 0] += 1
        }
        return (0..<7).map { offset in
            let weekday = (calendar.firstWeekday - 1 + offset) % 7 + 1
            let n = seen[weekday] ?? 0
            return (weekday, n == 0 ? 0 : Double(totals[weekday] ?? 0) / Double(n))
        }
    }

    /// 0 for a quiet day, then 1–4 by share of the busiest day.
    func level(_ count: Int, peak: Int) -> Int {
        guard count > 0, peak > 0 else { return 0 }
        return min(4, max(1, Int((Double(count) / Double(peak) * 4).rounded(.up))))
    }
}

// MARK: Every day

/// A square for every day of the period, one column per week.
struct ActivityHeatmap: View {
    let data: ActivityDays
    @State private var hovered: Date?
    @State private var width: CGFloat = 400

    private static let gap: CGFloat = 3
    private static let labelWidth: CGFloat = 30

    var body: some View {
        let weeks = columns
        let peak = data.days.map(data.count).max() ?? 0
        VStack(alignment: .leading, spacing: Space.md) {
            figures
            grid(weeks, peak: peak)
            HStack {
                Text(readout)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(hovered == nil ? .tertiary : .primary)
                Spacer()
                legend
            }
        }
    }

    /// Weeks of seven slots, nil where a slot falls outside the period.
    private var columns: [[Date?]] {
        guard let first = data.days.first else { return [] }
        let cal = data.calendar
        let lead = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        let slots: [Date?] = Array(repeating: nil, count: lead) + data.days.map { Optional($0) }
        return stride(from: 0, to: slots.count, by: 7).map { i in
            let week = Array(slots[i..<min(i + 7, slots.count)])
            return week + Array(repeating: nil, count: 7 - week.count)
        }
    }

    private func grid(_ weeks: [[Date?]], peak: Int) -> some View {
        let count = CGFloat(max(weeks.count, 1))
        let cell = min(16, max(4, ((width - Self.labelWidth) / count - Self.gap).rounded(.down)))
        return VStack(alignment: .leading, spacing: Self.gap) {
                monthLabels(weeks, cell: cell)
                HStack(alignment: .top, spacing: Self.gap) {
                    weekdayLabels(cell: cell)
                    ForEach(weeks.indices, id: \.self) { w in
                        VStack(spacing: Self.gap) {
                            ForEach(0..<7, id: \.self) { d in
                                square(weeks[w][d], peak: peak, size: cell)
                            }
                        }
                }
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder
    private func square(_ day: Date?, peak: Int, size: CGFloat) -> some View {
        if let day {
            let level = data.level(data.count(day), peak: peak)
            RoundedRectangle(cornerRadius: min(Radius.xs, size / 4))
                .fill(Self.fill(level))
                .frame(width: size, height: size)
                .overlay {
                    if hovered == day {
                        RoundedRectangle(cornerRadius: min(Radius.xs, size / 4))
                            .strokeBorder(Color.primary.opacity(0.6), lineWidth: 1)
                    }
                }
                .onHover { inside in
                    if inside { hovered = day } else if hovered == day { hovered = nil }
                }
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }

    static func fill(_ level: Int) -> Color {
        switch level {
        case 0: Color.primary.opacity(0.07)
        case 1: Color.accentColor.opacity(0.3)
        case 2: Color.accentColor.opacity(0.5)
        case 3: Color.accentColor.opacity(0.75)
        default: Color.accentColor
        }
    }

    private func monthLabels(_ weeks: [[Date?]], cell: CGFloat) -> some View {
        let cal = data.calendar
        let format = Date.FormatStyle().month(.abbreviated)
        return HStack(spacing: Self.gap) {
            Color.clear.frame(width: Self.labelWidth - Self.gap, height: 14)
            ForEach(weeks.indices, id: \.self) { w in
                let days = weeks[w].compactMap { $0 }
                let starts = days.first { cal.component(.day, from: $0) == 1 }
                let soon = weeks.dropFirst().prefix(2).joined().contains { $0.map { cal.component(.day, from: $0) == 1 } ?? false }
                let label = starts ?? (w == 0 && !soon ? days.first : nil)
                Color.clear
                    .frame(width: cell, height: 14)
                    .overlay(alignment: .leading) {
                        if let label {
                            Text(label, format: format)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
            }
        }
    }

    private func weekdayLabels(cell: CGFloat) -> some View {
        let cal = data.calendar
        let names = cal.shortWeekdaySymbols
        return VStack(alignment: .leading, spacing: Self.gap) {
            ForEach(0..<7, id: \.self) { row in
                let weekday = (cal.firstWeekday - 1 + row) % 7
                Text(row % 2 == 0 ? names[weekday] : "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: Self.labelWidth - Self.gap, height: cell, alignment: .leading)
            }
        }
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: Space.xxl) {
            figure("Best day", value: data.best?.count ?? 0,
                   note: data.best.map { $0.day.formatted(.dateTime.month(.abbreviated).day()) } ?? "None yet")
            figure("Per active day", value: data.perActiveDay, note: "captures")
            figure("Longest streak", value: data.longestStreak, note: data.longestStreak == 1 ? "day" : "days")
            figure("Active days", value: data.activeDays, note: "of \(data.days.count)")
        }
    }

    private func figure(_ title: String, value: Int, note: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value, format: .number).font(.title2.weight(.semibold)).monospacedDigit()
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var legend: some View {
        HStack(spacing: Space.xs) {
            Text("Less").font(.caption).foregroundStyle(.secondary)
            ForEach(0..<5, id: \.self) { level in
                RoundedRectangle(cornerRadius: 2).fill(Self.fill(level)).frame(width: 10, height: 10)
            }
            Text("More").font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Darker squares mean more captures")
    }

    private var readout: String {
        guard let hovered else {
            return "Hover over a square for its count."
        }
        let n = data.count(hovered)
        let date = hovered.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        return "\(date): \(n == 0 ? "no" : n.formatted()) capture\(n == 1 ? "" : "s")"
    }
}

// MARK: Adding up

/// The running total of captures through the period.
struct ActivityCumulative: View {
    let data: ActivityDays
    @State private var hovered: Date?

    var body: some View {
        let points = data.cumulative
        let top = points.last?.total ?? 0
        let selected = hovered.flatMap { date in points.last { $0.day <= date } }
        VStack(alignment: .leading, spacing: Space.sm) {
            Chart {
                ForEach(points, id: \.day) { point in
                    AreaMark(x: .value("Day", point.day), y: .value("Captures", point.total))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(Color.accentColor.opacity(0.15))
                    LineMark(x: .value("Day", point.day), y: .value("Captures", point.total))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(Color.accentColor)
                }
                if let selected {
                    RuleMark(x: .value("Day", selected.day))
                        .foregroundStyle(.secondary.opacity(0.5))
                    PointMark(x: .value("Day", selected.day), y: .value("Captures", selected.total))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .chartYScale(domain: 0...max(top, 4))
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .chartXSelection(value: $hovered)
            .frame(height: 160)

            Text(selected.map { "By \($0.day.formatted(.dateTime.month(.abbreviated).day())): \($0.total.formatted()) capture\($0.total == 1 ? "" : "s")" }
                 ?? "Hover along the line to see the total on any day.")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(selected == nil ? .tertiary : .primary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

// MARK: Weekly rhythm

/// The average number of captures on each weekday, quiet days included.
struct ActivityWeekdays: View {
    let data: ActivityDays
    @State private var hovered: String?

    var body: some View {
        let cal = data.calendar
        let rows = data.weekdays.map { (name: cal.shortWeekdaySymbols[$0.weekday - 1],
                                        full: cal.weekdaySymbols[$0.weekday - 1], average: $0.average) }
        let peak = rows.map(\.average).max() ?? 0
        let selected = hovered.flatMap { name in rows.first { $0.name == name } }
        VStack(alignment: .leading, spacing: Space.sm) {
            Chart(rows, id: \.name) { row in
                BarMark(x: .value("Day", row.name), y: .value("Average", row.average), width: .ratio(0.7))
                    .foregroundStyle(Color.accentColor.opacity(peak > 0 && row.average == peak ? 1 : 0.4))
                    .opacity(hovered == nil || hovered == row.name ? 1 : 0.6)
                    .cornerRadius(Radius.xs)
            }
            .chartXScale(domain: rows.map(\.name))
            .chartYScale(domain: 0...max(peak, 1))
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
            .chartXSelection(value: $hovered)
            .frame(height: 160)

            Text(selected.map { "\($0.full)s: \($0.average.formatted(.number.precision(.fractionLength(0...1)))) captures on average" }
                 ?? (peak > 0 ? "\(rows.first { $0.average == peak }?.full ?? "") is your busiest day." : "Hover over a bar to see its average."))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(selected == nil ? .tertiary : .primary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}
