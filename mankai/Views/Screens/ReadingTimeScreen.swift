//
//  ReadingTimeScreen.swift
//  mankai
//
//  Created by Travis XU on 2/1/2027.
//

import Charts
import SwiftUI

// MARK: - Models

private enum ReadingTimePeriod: String, CaseIterable, Identifiable {
    case day
    case week
    case month
    case year

    var id: String { rawValue }

    var titleKey: LocalizedStringKey {
        switch self { case .day: "day" case .week: "week" case .month: "month" case .year: "year"
        }
    }

    var summaryLabelKey: LocalizedStringKey { self == .day ? "total" : "dailyAverage" }

    var calendarComponent: Calendar.Component {
        switch self { case .day: .day case .week: .weekOfYear case .month: .month case .year: .year
        }
    }

    var barUnit: Calendar.Component {
        switch self { case .day: .hour case .week, .month: .day case .year: .month
        }
    }

    func startOfPeriod(for date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.dateInterval(of: calendarComponent, for: date)?.start
            ?? calendar.startOfDay(for: date)
    }

    func interval(offset: Int, referenceDate: Date) -> DateInterval {
        let calendar = Calendar.current
        let baseStart = startOfPeriod(for: referenceDate)
        let start =
            calendar.date(byAdding: calendarComponent, value: offset, to: baseStart) ?? baseStart
        let end =
            calendar.date(byAdding: calendarComponent, value: 1, to: start)
            ?? start.addingTimeInterval(86_400)
        return DateInterval(start: start, end: end)
    }

    func offset(for date: Date, referenceDate: Date) -> Int {
        Calendar.current
            .dateComponents(
                [calendarComponent], from: startOfPeriod(for: referenceDate),
                to: startOfPeriod(for: date)
            )
            .value(for: calendarComponent) ?? 0
    }

    func title(for interval: DateInterval) -> String {
        switch self { case .day: interval.start.formatted(date: .abbreviated, time: .omitted)
            case .week:
                "\(interval.start.formatted(date: .abbreviated, time: .omitted)) – \((Calendar.current.date(byAdding: .day, value: -1, to: interval.end) ?? interval.start).formatted(date: .abbreviated, time: .omitted))"
            case .month: interval.start.formatted(.dateTime.year().month(.wide))
            case .year: interval.start.formatted(.dateTime.year())
        }
    }

    func bucketDate(for date: Date) -> Date {
        switch self { case .day: date case .week, .month: Calendar.current.startOfDay(for: date)
            case .year: Calendar.current.dateInterval(of: .month, for: date)?.start ?? date
        }
    }

    func summaryDuration(total: Int, in interval: DateInterval, now: Date = Date()) -> Int {
        self == .day ? total : average(total, over: .day, in: interval, now: now)
    }

    func averageBarDuration(total: Int, in interval: DateInterval, now: Date = Date()) -> Int {
        self == .day ? 0 : average(total, over: barUnit, in: interval, now: now)
    }

    private func average(
        _ total: Int, over unit: Calendar.Component, in interval: DateInterval, now: Date
    ) -> Int {
        guard total > 0 else { return 0 }
        let calendar = Calendar.current
        let currentEnd = calendar.dateInterval(of: unit, for: now)?.end ?? now
        let effectiveEnd = min(interval.end, currentEnd)
        guard effectiveEnd > interval.start else { return 0 }
        let count = max(
            1,
            calendar.dateComponents([unit], from: interval.start, to: effectiveEnd).value(for: unit)
                ?? 1)
        return total / count
    }
}

private struct ReadingTimeChartBucket: Identifiable {
    let date: Date
    let duration: Int
    var id: Date { date }
}

private struct ReadingTimeMangaSummary: Identifiable {
    struct ID: Hashable {
        let mangaId: String
        let pluginId: String
    }

    let mangaId: String
    let pluginId: String
    let duration: Int
    let hours: [Int]

    var id: ID { ID(mangaId: mangaId, pluginId: pluginId) }
}

private struct ReadingTimePeriodSummary {
    var totalDuration = 0
    var summaryDuration = 0
    var mangaSummaries: [ReadingTimeMangaSummary] = []

    init() {}

    init(records: [ReadingTimeModel], period: ReadingTimePeriod, interval: DateInterval) {
        totalDuration = records.reduce(0) { $0 + $1.duration }
        summaryDuration = period.summaryDuration(total: totalDuration, in: interval)

        let grouped = Dictionary(grouping: records) {
            ReadingTimeMangaSummary.ID(mangaId: $0.mangaId, pluginId: $0.pluginId)
        }
        mangaSummaries =
            grouped.map { key, group in
                ReadingTimeMangaSummary(
                    mangaId: key.mangaId, pluginId: key.pluginId,
                    duration: group.reduce(0) { $0 + $1.duration }, hours: group.map(\.hour))
            }
            .sorted {
                $0.duration != $1.duration ? $0.duration > $1.duration : $0.mangaId < $1.mangaId
            }
    }
}

private struct ReadingTimeChartData {
    var buckets: [ReadingTimeChartBucket] = []
    var maxBucketDuration = 0
    var averageBarDuration = 0

    private var axisScale: Double { maxBucketDuration >= 3600 ? 3600.0 : 60.0 }

    func axisValue(for seconds: Int) -> Double { Double(seconds) / axisScale }
    func seconds(for axisValue: Double) -> Int { Int((axisValue * axisScale).rounded()) }

    init() {}

    init(records: [ReadingTimeModel], period: ReadingTimePeriod, interval: DateInterval) {
        var totalsByDate: [Date: Int] = [:]
        var total = 0
        for record in records {
            total += record.duration
            totalsByDate[period.bucketDate(for: record.bucketDate), default: 0] += record.duration
        }

        buckets = totalsByDate.map { ReadingTimeChartBucket(date: $0.key, duration: $0.value) }
            .sorted { $0.date < $1.date }
        maxBucketDuration = buckets.map(\.duration).max() ?? 0
        averageBarDuration = period.averageBarDuration(total: total, in: interval)
    }
}

// MARK: - Helpers

@MainActor private enum ReadingTimeFormatter {
    private static let zeroMinute = makeFormatter([.minute], zeroBehavior: .default)
    private static let second = makeFormatter([.second])
    private static let hourMinute = makeFormatter([.hour, .minute])

    private static func makeFormatter(
        _ units: NSCalendar.Unit,
        zeroBehavior: DateComponentsFormatter.ZeroFormattingBehavior = .dropAll
    ) -> DateComponentsFormatter {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = units
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = zeroBehavior
        return formatter
    }

    static func format(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        if clamped == 0 { return zeroMinute.string(from: 0) ?? "0m" }
        if clamped < 60 { return second.string(from: TimeInterval(clamped)) ?? "\(clamped)s" }
        return hourMinute.string(from: TimeInterval(clamped)) ?? "\(clamped / 60)m"
    }
}

extension ReadingTimeModel {
    fileprivate static func date(forHour hour: Int) -> Date {
        Date(timeIntervalSince1970: Double(hour) * 3600)
    }

    fileprivate var bucketDate: Date { Self.date(forHour: hour) }
}

@MainActor private func fetchReadingTimeRecords(in interval: DateInterval) -> [ReadingTimeModel] {
    ReadingTimeService.shared
        .getAll(
            from: ReadingTimeModel.hour(for: interval.start),
            to: ReadingTimeModel.hour(for: interval.end)
        )
        .filter { $0.bucketDate >= interval.start && $0.bucketDate < interval.end }
}

// MARK: - ReadingTimeScreen

struct ReadingTimeScreen: View {
    private let mostReadPageSize = 5

    @State private var selectedPeriod: ReadingTimePeriod = .week
    @State private var selectedOffset = 0
    @State private var referenceDate = Date()
    @State private var earliestHour: Int?
    @State private var refreshToken = 0
    @State private var periodSummary = ReadingTimePeriodSummary()
    @State private var mostReadLimit = 5
    @State private var alertError: (title: LocalizedStringKey, message: String)?
    @State private var showingClearConfirmation = false
    @State private var showingDatePicker = false
    @State private var isClearing = false

    private var earliestDate: Date? { earliestHour.map(ReadingTimeModel.date(forHour:)) }

    private var minOffset: Int {
        earliestDate.map { min(0, selectedPeriod.offset(for: $0, referenceDate: referenceDate)) }
            ?? 0
    }

    private var currentInterval: DateInterval {
        selectedPeriod.interval(offset: selectedOffset, referenceDate: referenceDate)
    }

    var body: some View {
        ZStack {
            if earliestHour == nil {
                ContentUnavailableView(
                    "noReadingTime", systemImage: "hourglass",
                    description: Text("noReadingTimeDescription"))
            } else {
                List {
                    chartSection
                    mostReadSection
                }
            }
        }
        .navigationTitle("readingTime").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingClearConfirmation = true
                } label: {
                    Label("clearReadingTime", systemImage: "trash")
                }
                .disabled(earliestHour == nil || isClearing)
                .confirmationDialog(
                    "clearReadingTime", isPresented: $showingClearConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("clearReadingTime", role: .destructive) {
                        Task { await clearReadingTime() }
                    }
                    Button("cancel", role: .cancel) {}
                } message: {
                    Text("clearReadingTimeMessage")
                }
            }
        }
        .onAppear {
            referenceDate = Date()
            reloadData()
        }
        .onReceive(ReadingTimeService.shared.objectWillChange) { reloadData() }
        .onChange(of: selectedPeriod) { _, _ in
            mostReadLimit = mostReadPageSize
            if selectedOffset == 0 { loadCurrentPeriod() } else { selectedOffset = 0 }
        }
        .onChange(of: selectedOffset) { _, _ in
            mostReadLimit = mostReadPageSize
            loadCurrentPeriod()
        }
        .alert(
            alertError?.title ?? "",
            isPresented: .init(get: { alertError != nil }, set: { if !$0 { alertError = nil } })
        ) {
            Button("ok", role: .cancel) {}
        } message: {
            if let message = alertError?.message { Text(message) }
        }
        .sheet(isPresented: $showingDatePicker) {
            let lowerBound = earliestDate.map { min($0, referenceDate) } ?? referenceDate
            let range = lowerBound...referenceDate
            let initialDate = min(max(currentInterval.start, range.lowerBound), range.upperBound)
            ReadingTimeDatePickerSheet(initialDate: initialDate, range: range) { pickedDate in
                let targetOffset = selectedPeriod.offset(
                    for: pickedDate, referenceDate: referenceDate)
                selectedOffset = min(max(targetOffset, minOffset), 0)
            }
        }
    }

    @ViewBuilder private var chartSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedPeriod.summaryLabelKey).font(.caption).fontWeight(.semibold)
                        .foregroundStyle(.secondary)

                    Text(ReadingTimeFormatter.format(periodSummary.summaryDuration))
                        .font(.title.bold()).monospacedDigit()

                    Button {
                        showingDatePicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(selectedPeriod.title(for: currentInterval))
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                TabView(selection: $selectedOffset) {
                    ForEach(minOffset...0, id: \.self) { offset in
                        ReadingTimeChartPage(
                            period: selectedPeriod, offset: offset, referenceDate: referenceDate,
                            refreshToken: refreshToken
                        )
                        .tag(offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never)).id(selectedPeriod).frame(height: 200)
                .accessibilityIdentifier(AccessibilityID.ReadingTime.chart)
            }
            .padding(.vertical, 4)

            if selectedPeriod != .day {
                LabeledContent("totalReadingTime") {
                    Text(ReadingTimeFormatter.format(periodSummary.totalDuration)).monospacedDigit()
                }
            }
        } header: {
            Picker("period", selection: $selectedPeriod) {
                ForEach(ReadingTimePeriod.allCases) { period in Text(period.titleKey).tag(period) }
            }
            .pickerStyle(.segmented).textCase(nil).padding(.bottom, 8)
        }
    }

    @ViewBuilder private var mostReadSection: some View {
        Section("mostRead") {
            let summaries = periodSummary.mangaSummaries
            if summaries.isEmpty {
                Text("noReadingTimeForPeriod").foregroundStyle(.secondary)
            } else {
                let maxDuration = max(summaries.first?.duration ?? 1, 1)
                let visibleSummaries = Array(summaries.prefix(mostReadLimit))

                ForEach(visibleSummaries) { summary in
                    ReadingTimeMangaRow(summary: summary, maxDuration: maxDuration)
                        .deleteDisabled(isClearing || selectedPeriod != .day)
                }
                .onDelete { offsets in
                    guard !isClearing, selectedPeriod == .day else { return }
                    let items = offsets.compactMap {
                        visibleSummaries.indices.contains($0) ? visibleSummaries[$0] : nil
                    }
                    Task { for item in items { await removeMangaSummary(item) } }
                }

                if summaries.count > mostReadLimit {
                    Button("showMore") { mostReadLimit += mostReadPageSize }
                }
            }
        }
    }

    private func reloadData() {
        refreshToken += 1
        earliestHour = ReadingTimeService.shared.earliestHour()
        selectedOffset = max(selectedOffset, minOffset)
        loadCurrentPeriod()
    }

    private func loadCurrentPeriod() {
        guard earliestHour != nil else {
            periodSummary = ReadingTimePeriodSummary()
            return
        }
        let interval = currentInterval
        periodSummary = ReadingTimePeriodSummary(
            records: fetchReadingTimeRecords(in: interval), period: selectedPeriod,
            interval: interval)
    }

    private func removeMangaSummary(_ summary: ReadingTimeMangaSummary) async {
        do {
            for hour in summary.hours {
                _ = try await ReadingTimeService.shared.remove(
                    mangaId: summary.mangaId, pluginId: summary.pluginId, hour: hour)
            }
        } catch {
            Logger.ui.error("Failed to remove reading time record", error: error)
            alertError = ("failedToRemoveReadingTimeRecord", error.localizedDescription)
        }
    }

    private func clearReadingTime() async {
        guard !isClearing else { return }
        isClearing = true
        defer { isClearing = false }

        do { try await ReadingTimeService.shared.clear() } catch {
            Logger.ui.error("Failed to clear reading time", error: error)
            alertError = ("failedToClearReadingTime", error.localizedDescription)
        }
    }
}

// MARK: - Chart Page

private struct ReadingTimeChartPage: View {
    let period: ReadingTimePeriod
    let offset: Int
    let referenceDate: Date
    let refreshToken: Int

    @State private var chartData = ReadingTimeChartData()

    private var interval: DateInterval {
        period.interval(offset: offset, referenceDate: referenceDate)
    }

    var body: some View {
        let averageValue = chartData.axisValue(for: chartData.averageBarDuration)

        Chart {
            ForEach(chartData.buckets) { bucket in
                BarMark(
                    x: .value("time", bucket.date, unit: period.barUnit),
                    y: .value("readingTime", chartData.axisValue(for: bucket.duration)))
            }

            if chartData.averageBarDuration > 0 {
                RuleMark(y: .value("average", averageValue))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(.green)
            }
        }
        .chartXScale(domain: interval.start...interval.end)
        .chartXAxis {
            switch period { case .day:
                AxisMarks(values: .stride(by: .hour, count: 6)) {
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.hour())
                }
                case .week:
                    AxisMarks(values: .stride(by: .day)) {
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                    }
                case .month: AxisMarks()
                case .year:
                    AxisMarks(values: .stride(by: .month)) {
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.narrow))
                    }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine()
                if value.index == 0 || value.index == value.count - 1 {
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(ReadingTimeFormatter.format(chartData.seconds(for: number)))
                        }
                    }
                }
            }

            if chartData.averageBarDuration > 0 {
                AxisMarks(position: .trailing, values: [averageValue]) {
                    AxisValueLabel { Text("avg").foregroundStyle(.green) }
                }
            }
        }
        .padding(.top, 8)
        .task(id: refreshToken) {
            let currentInterval = interval
            chartData = ReadingTimeChartData(
                records: fetchReadingTimeRecords(in: currentInterval), period: period,
                interval: currentInterval)
        }
    }
}

// MARK: - Manga Row

private struct ReadingTimeMangaRow: View {
    let summary: ReadingTimeMangaSummary
    let maxDuration: Int

    @State private var manga: Manga?
    @State private var plugin: Plugin?
    @State private var isLoading = true

    private var ratio: Double {
        guard maxDuration > 0 else { return 0 }
        return min(max(Double(summary.duration) / Double(maxDuration), 0), 1)
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                NavigationLink {
                    if let manga, let plugin {
                        MangaDetailsScreen(plugin: plugin, manga: manga)
                    } else {
                        ContentUnavailableView {
                            Label("somethingWentWrong", systemImage: "exclamationmark.circle")
                        } description: {
                            Text("failedToLoadMangaDetails")
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        MangaCoverView(coverUrl: manga?.cover, plugin: plugin)
                            .aspectRatio(3 / 4, contentMode: .fit)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(manga?.title ?? summary.mangaId).lineLimit(1)

                                if plugin?.supports(.sync) == false {
                                    Image("custom.arrow.trianglehead.2.clockwise.rotate.90.slash")
                                        .foregroundStyle(.orange).font(.subheadline)
                                }
                            }

                            GeometryReader { geometry in
                                let maxBarWidth = max(0, geometry.size.width - 72)
                                let barWidth = max(4, maxBarWidth * ratio)

                                HStack(spacing: 6) {
                                    Capsule().fill(.tertiary).frame(width: barWidth, height: 5)

                                    Text(ReadingTimeFormatter.format(summary.duration))
                                        .font(.caption).foregroundStyle(.secondary)
                                        .monospacedDigit().lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)

                                    Spacer(minLength: 0)
                                }
                                .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(height: 16)
                        }
                    }
                }
            }
        }
        .frame(height: 60).task(id: summary.id) { await loadMangaData() }
    }

    private func loadMangaData() async {
        isLoading = true
        manga = nil
        plugin =
            PluginService.shared.getPlugin(summary.pluginId)
            ?? BrowseService.shared.getPlugin(summary.pluginId)

        let key = MangaSnapshotService.Key(pluginId: summary.pluginId, mangaId: summary.mangaId)
        do {
            var resolvedManga =
                try await MangaSnapshotService.shared.fetchSnapshots(ids: [key])[key]
            try Task.checkCancellation()
            if resolvedManga == nil, let plugin {
                if plugin.supports(.batchMangas) {
                    resolvedManga = try await plugin.getManga(id: summary.mangaId)
                } else if plugin.supports(.mangaDetails) {
                    resolvedManga = try await plugin.getDetailedManga(summary.mangaId).toManga()
                }
            }
            try Task.checkCancellation()
            self.manga = resolvedManga
        } catch is CancellationError { return } catch {
            Logger.ui.error("Failed to fetch manga for reading time", error: error)
        }

        isLoading = false
    }
}

// MARK: - Date Picker Sheet

private struct ReadingTimeDatePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedDate: Date

    let range: ClosedRange<Date>
    let onConfirm: (Date) -> Void

    init(initialDate: Date, range: ClosedRange<Date>, onConfirm: @escaping (Date) -> Void) {
        _selectedDate = State(initialValue: initialDate)
        self.range = range
        self.onConfirm = onConfirm
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker(
                    "period", selection: $selectedDate, in: range, displayedComponents: .date
                )
                .datePickerStyle(.graphical).labelsHidden().padding(.horizontal)
            }
            .scrollBounceBehavior(.basedOnSize).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("done") {
                        onConfirm(selectedDate)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium]).presentationDragIndicator(.visible)
    }
}
