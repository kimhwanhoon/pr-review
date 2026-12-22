import Charts
import SwiftUI

/// What the agents read and wrote for one review. Claude Code also says what that costs at API prices.
struct Usage: Codable { let input: Int, output: Int, cost: Double? }

/// How much of a subscription is used up.
struct Limit: Decodable, Identifiable {
    let agent: Agent, window: String, used: Int, resets: Date?
    var id: String { "\(agent.rawValue) \(window)" }
    var name: String {
        switch window {
        case "session": String(localized: "5시간 한도")
        case "week": String(localized: "주간 한도")
        default: String(localized: "주간 한도 (\(window))")
        }
    }
}

struct StatisticsPage: View {
    private var model = Model.shared
    @State private var days = 90
    @State private var pointed: Date?

    var body: some View {
        let reviews = model.reviews.filter { days == 0 || $0.date > .now.addingTimeInterval(-Double(days) * 86400) }
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                Picker("기간", selection: $days) {
                    Text("30일").tag(30)
                    Text("90일").tag(90)
                    Text("전체").tag(0)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if reviews.isEmpty { Text("이 기간에 게시한 리뷰가 없습니다.").foregroundStyle(.secondary) } else {
                    numbers(reviews)
                    weekly(reviews)
                    efforts(reviews)
                }
                subscriptions
            }
            .page()
        }
        .navigationTitle("통계")
        .task { await model.loadLimits() }
    }

    private func numbers(_ reviews: [Review]) -> some View {
        let findings = reviews.flatMap(\.findings), times = reviews.compactMap(\.seconds)
        let fixed = reviews.flatMap(\.threads).filter { $0.verdict == "fixed" }.count, important = findings.filter { $0.severity == "important" }.count
        return Grid(alignment: .topLeading, horizontalSpacing: 36, verticalSpacing: 20) {
            GridRow {
                Figure(value: String(reviews.count), name: String(localized: "게시한 리뷰"), more: String(localized: "PR \(Set(reviews.map(\.key)).count)개"))
                Figure(value: String(findings.count), name: String(localized: "찾은 지적"), more: String(localized: "중요한 것 \(important)개"))
                Figure(value: String(fixed), name: String(localized: "해결된 지적"), more: String(localized: "다시 리뷰해 확인한 것"))
                if !times.isEmpty { Figure(value: time(times.reduce(0, +) / times.count), name: String(localized: "리뷰 한 번에"), more: String(localized: "모두 더하면 \(time(times.reduce(0, +)))")) }
            }
        }
    }

    private func weekly(_ reviews: [Review]) -> some View {
        let calendar = Calendar.current
        let week = { (date: Date) in calendar.dateInterval(of: .weekOfYear, for: date)!.start }
        let byWeek = Dictionary(grouping: reviews) { week($0.date) }
        // At least eight weeks, so that the first review does not fill the page; weeks without one count as 0.
        let first = min(byWeek.keys.min()!, calendar.date(byAdding: .weekOfYear, value: -7, to: week(.now))!)
        let weeks = Array(sequence(first: first) { calendar.date(byAdding: .weekOfYear, value: 1, to: $0) }.prefix { $0 <= .now })
        let at = pointed.map(week)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("한 주에 게시한 리뷰").font(.title3).fontWeight(.semibold)
                Spacer()
                if let at, weeks.contains(at) {
                    let these = byWeek[at] ?? []
                    Text("\(at.formatted(.dateTime.month().day()))부터: 리뷰 \(these.count)번, 지적 \(these.flatMap(\.findings).count)개").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Chart(weeks, id: \.self) { start in
                BarMark(x: .value("주", start, unit: .weekOfYear), y: .value("리뷰", byWeek[start]?.count ?? 0), width: .ratio(0.55))
                    .foregroundStyle(Color.pencil.opacity(at == nil || at == start ? 1 : 0.35))
                    .clipShape(.rect(topLeadingRadius: 4, topTrailingRadius: 4))
            }
            .chartXSelection(value: $pointed)
            .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: max(weeks.count / 8, 1))) { AxisValueLabel(format: .dateTime.month(.defaultDigits).day(), centered: true) } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                if let n = value.as(Double.self), n == n.rounded() { AxisGridLine().foregroundStyle(.quaternary); AxisValueLabel() }
            } }
            .frame(height: 180)
        }
    }

    private func efforts(_ reviews: [Review]) -> some View {
        let costs = reviews.contains { $0.usage?.cost != nil }
        return VStack(alignment: .leading, spacing: 10) {
            Text("강도별 평균").font(.title3).fontWeight(.semibold)
            Grid(alignment: .trailing, horizontalSpacing: 28, verticalSpacing: 9) {
                GridRow {
                    Text("강도").gridColumnAlignment(.leading)
                    Text("리뷰 수"); Text("바뀐 줄"); Text("지적 수"); Text("시간"); Text("토큰")
                    if costs { Text("비용") }
                }
                .font(.callout).foregroundStyle(.secondary)
                ForEach(["low", "medium", "high", "xhigh"], id: \.self) { level in
                    let these = reviews.filter { $0.level == level }
                    if !these.isEmpty {
                        Divider()
                        GridRow {
                            Text(verbatim: level)
                            Text(these.count, format: .number)
                            Text(average(these.compactMap(\.lines).map(Double.init)).map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "–")
                            Text(average(these.map { Double($0.findings.count) }).map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "–")
                            Text(average(these.compactMap(\.seconds).map(Double.init)).map { time(Int($0)) } ?? "–")
                            Text(average(these.compactMap(\.usage).map { Double($0.input + $0.output) }).map { $0.formatted(.number.notation(.compactName)) } ?? "–")
                            if costs { Text(average(these.compactMap { $0.usage?.cost }).map { $0.formatted(.currency(code: "USD").presentation(.narrow)) } ?? "–") }
                        }
                        .monospacedDigit()
                    }
                }
            }
            if costs { Text("비용은 API 요금으로 환산한 값입니다. 구독으로 쓰면 이만큼 청구되는 것이 아닙니다.").font(.callout).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var subscriptions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("구독 사용량").font(.title3).fontWeight(.semibold)
            if let limits = model.limits {
                if limits.isEmpty { Text("사용량을 읽지 못했습니다.").foregroundStyle(.secondary) }
                ForEach(Agent.allCases, id: \.self) { agent in
                    let mine = limits.filter { $0.agent == agent }
                    if !mine.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Text(verbatim: agent.name).fontWeight(.medium)
                            ForEach(mine) { limit in
                                HStack(spacing: 14) {
                                    Text(limit.name).frame(width: 150, alignment: .leading)
                                    ProgressView(value: Double(min(limit.used, 100)), total: 100).tint(limit.used >= 90 ? .important : .pencil)
                                    Text(verbatim: "\(limit.used)%").monospacedDigit().frame(width: 44, alignment: .trailing)
                                    Text(limit.resets.map { String(localized: "\($0.formatted(.dateTime.month().day().hour().minute()))에 초기화") } ?? "").foregroundStyle(.secondary).frame(width: 190, alignment: .leading)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                Text("이 앱뿐 아니라 계정에서 쓴 양 전체입니다.").font(.callout).foregroundStyle(.secondary)
            } else { ProgressView().controlSize(.small) }
        }
    }

    private func average(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
    private func time(_ seconds: Int) -> String { Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)) }
}

private struct Figure: View {
    let value: String, name: String, more: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).foregroundStyle(.secondary)
            Text(value).font(.system(size: 30, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(more).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
