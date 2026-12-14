#if os(macOS)
import LocalHistoryCore
import LocalHistoryQueryCLI
import SwiftUI

/// Use the same physical phone and daily maximum as the quota view, including on days without an upload.
struct GoalongPhoneUsageSnapshot: Sendable {
    struct Entry: Identifiable, Sendable {
        let device: GoalongDeviceUsageDevice
        let value: GoalongDeviceUsageDay?
        var id: String { GoalongDeviceUsageStore.physicalDeviceKey(device) }
    }

    let day: String
    let entries: [Entry]

    init(day: String, root: URL) {
        self.day = day
        let days = GoalongDeviceUsageStore.days(on: day, root: root)
        var rows = GoalongDeviceUsageStore.onePerDevice(days).map { Entry(device: $0.device, value: $0) }
        var seen = Set(rows.map(\.id))
        let others = GoalongDeviceUsageStore.knownDevices(root: root, excluding: Set(days.map(\.device.id)))
        for device in others where seen.insert(GoalongDeviceUsageStore.physicalDeviceKey(device)).inserted {
            rows.append(Entry(device: device, value: nil))
        }
        entries = rows.sorted { $0.id < $1.id }
    }
}

/// r59: the Android devices imported by `goalong device-usage import`, for the page's day: screen-on total, pickups,
/// notifications, hours, apps and sites. Reads the local archive only (no network, no adb from the app).
struct GoalongPhoneUsageSection: View {
    var day: Date
    /// Changes when the page refreshes; the section then reads the archive again.
    var refreshToken: Date?
    /// Supply independent navigation when the Apple controls are absent.
    var selectDay: ((Date) -> Void)? = nil
    @State private var snapshot: GoalongPhoneUsageSnapshot?
    @State private var revision = 0
    @Environment(\.goalongReduceMotion) private var reduceMotion

    private struct Request: Equatable {
        let day: String
        let refresh: Date?
        let revision: Int
    }

    var body: some View {
        let request = Request(day: GoalongDeviceUsageFile.dayString(day), refresh: refreshToken, revision: revision)
        return VStack(alignment: .leading, spacing: 14) {
            if let snapshot, !snapshot.entries.isEmpty {
                HStack {
                    Text("Téléphones").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    if let selectDay {
                        DateSelectionControl(date: day, onChange: selectDay)
                        Button { revision += 1 } label: { Label("Actualiser", systemImage: "arrow.clockwise") }
                            .accessibilityLabel("Actualiser les données des téléphones")
                    }
                }
                if snapshot.day == request.day {
                    ForEach(snapshot.entries) { entry in
                        if let value = entry.value { card(value) } else { empty(entry.device) }
                    }
                } else {
                    ProgressView("Lecture des données des téléphones…").controlSize(.small)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen-time-android")
        .onReceiveWhileShown(NotificationCenter.default.publisher(for: PhoneLinkService.usageStored)) { _ in revision += 1 }
        .onReceiveWhileShown(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in revision += 1 }
        .taskWhenShown(id: request) {
            let root = AppPaths.applicationSupportDirectory
            let next = await Task.detached(priority: .userInitiated) {
                GoalongPhoneUsageSnapshot(day: request.day, root: root)
            }.value
            guard !Task.isCancelled else { return }
            snapshot = next
        }
    }

    private func empty(_ device: GoalongDeviceUsageDevice) -> some View {
        GoalongPlainBlock {
            HStack {
                Image(systemName: "smartphone").accessibilityHidden(true)
                Text(device.name)
                Spacer()
                Text("Aucune donnée disponible ce jour").foregroundStyle(LHTheme.secondaryText)
            }.font(.system(size: 13))
        }
    }

    private func card(_ value: GoalongDeviceUsageDay) -> some View {
        GoalongPlainBlock {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "smartphone").accessibilityHidden(true)
                    Text(value.device.name).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if let at = value.importedDate {
                        Text("Importé à \(GoalongUIFormat.time(at))").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 18) { totals(value) }
                    VStack(alignment: .leading, spacing: 6) { totals(value) }
                }.font(.system(size: 13)).foregroundStyle(LHTheme.text)
                if !value.hours.isEmpty { hours(value.hours) }
                if !value.apps.isEmpty {
                    rows("Apps", value.apps.prefix(8).map { ($0.label, $0.seconds, $0.opens > 0 ? FrenchCount.count($0.opens, "ouverture", "ouvertures") : nil) })
                }
                if !value.sites.isEmpty {
                    rows("Sites", value.sites.prefix(6).map { ($0.host, $0.seconds, nil) })
                }
            }
        }
        .accessibilityIdentifier("screen-time-android-\(value.device.id)")
    }

    @ViewBuilder private func totals(_ value: GoalongDeviceUsageDay) -> some View {
        Text(duration(value.screenOnSeconds)).font(.system(size: 26, weight: .semibold)).monospacedDigit()
            .goalongNumericTransition()
            .animation(reduceMotion ? nil : LHTheme.settle, value: value.screenOnSeconds)
            .accessibilityLabel("Écran allumé pendant \(duration(value.screenOnSeconds))")
        Text(FrenchCount.count(value.pickups, "prise en main", "prises en main"))
        Text(FrenchCount.count(value.notificationCount, "notification", "notifications"))
    }

    static func hourSummary(_ seconds: [Int: Double]) -> String {
        let values = (0..<24).compactMap { hour -> String? in
            guard let value = seconds[hour], value > 0 else { return nil }
            return "\(hour) h, \(GoalongAnalyticsFormatting.duration(value))"
        }
        return values.isEmpty ? "Aucune utilisation mesurée" : values.joined(separator: " · ")
    }

    private func hours(_ hours: [GoalongDeviceUsageHour]) -> some View {
        let seconds = Dictionary(hours.map { ($0.hour, $0.seconds) }, uniquingKeysWith: max)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { hour in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LHTheme.workData.opacity((seconds[hour] ?? 0) > 0 ? 1 : 0.15))
                        .frame(height: max(2, 44 * min(1, (seconds[hour] ?? 0) / 3600)))
                        .frame(maxWidth: .infinity)
                        .help("\(hour) h · \(seconds[hour].map(duration) ?? "Aucune donnée")")
                }
            }.frame(height: 44)
                // A refresh can change today's bars. Never animate away an old day's cards while reading a new day.
                .animation(reduceMotion ? nil : LHTheme.settle, value: seconds)
            HStack {
                Text("0 h"); Spacer(); Text("6 h"); Spacer(); Text("12 h"); Spacer(); Text("18 h"); Spacer(); Text("24 h")
            }.font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        // On macOS this group exposes its label but drops a separate accessibility value.
        .accessibilityLabel("Usage par heure. \(Self.hourSummary(seconds))")
    }

    private func rows(_ title: String, _ items: [(String, Double, String?)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.0).lineLimit(1).help(item.0)
                    Spacer()
                    if let detail = item.2 { Text(detail).foregroundStyle(LHTheme.secondaryText) }
                    Text(duration(item.1)).monospacedDigit().fixedSize().frame(minWidth: 64, alignment: .trailing)
                }.font(.system(size: 13))
            }
        }
    }

    private func duration(_ seconds: Double) -> String { GoalongAnalyticsFormatting.duration(seconds) }
}
#endif
