#if os(macOS)
import LocalHistoryCore
import LocalHistoryQueryCLI
import SwiftUI

/// r59: the Android devices imported by `goalong device-usage import`, for the page's day: screen-on total, pickups,
/// notifications, hours, apps and sites. Reads the local archive only (no network, no adb from the app).
struct GoalongPhoneUsageSection: View {
    var day: Date
    /// Changes when the page refreshes; the section then reads the archive again.
    var refreshToken: Date?
    @State private var days: [GoalongDeviceUsageDay] = []
    @State private var known: [GoalongDeviceUsageDevice] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !known.isEmpty {
                Text("Android").font(.system(size: 15, weight: .semibold))
                ForEach(known, id: \.id) { device in
                    if let value = days.first(where: { $0.device.id == device.id }) { card(value) } else { empty(device) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen-time-android")
        .onAppearWhenShown(perform: reload)
        .onChange(of: day) { _ in reload() }
        .onChange(of: refreshToken) { _ in reload() }
    }

    private func reload() {
        let root = AppPaths.applicationSupportDirectory
        days = GoalongDeviceUsageStore.days(on: GoalongDeviceUsageFile.dayString(day), root: root)
        known = GoalongDeviceUsageStore.knownDevices(root: root)
    }

    private func empty(_ device: GoalongDeviceUsageDevice) -> some View {
        GoalongPlainBlock {
            HStack {
                Image(systemName: "smartphone")
                Text(device.name)
                Spacer()
                Text("Aucune donnée importée ce jour").foregroundStyle(LHTheme.secondaryText)
            }.font(.system(size: 13))
        }
    }

    private func card(_ value: GoalongDeviceUsageDay) -> some View {
        GoalongPlainBlock {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "smartphone")
                    Text(value.device.name).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    if let at = value.importedDate {
                        Text("Importé à \(GoalongUIFormat.time(at))").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text(duration(value.screenOnSeconds)).font(.system(size: 26, weight: .semibold)).monospacedDigit()
                    Text(FrenchCount.count(value.pickups, "prise en main", "prises en main"))
                    Text(FrenchCount.count(value.notificationCount, "notification", "notifications"))
                }.font(.system(size: 13)).foregroundStyle(LHTheme.text)
                hours(value.hours)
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

    private func hours(_ hours: [GoalongDeviceUsageHour]) -> some View {
        let seconds = Dictionary(hours.map { ($0.hour, $0.seconds) }, uniquingKeysWith: max)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { hour in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LHTheme.accent.opacity((seconds[hour] ?? 0) > 0 ? 0.85 : 0.15))
                        .frame(height: max(2, 44 * min(1, (seconds[hour] ?? 0) / 3600)))
                        .frame(maxWidth: .infinity)
                }
            }.frame(height: 44)
            HStack {
                Text("0 h"); Spacer(); Text("6 h"); Spacer(); Text("12 h"); Spacer(); Text("18 h"); Spacer(); Text("24 h")
            }.font(.system(size: 10)).foregroundStyle(LHTheme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Usage par heure")
    }

    private func rows(_ title: String, _ items: [(String, Double, String?)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.0).lineLimit(1)
                    Spacer()
                    if let detail = item.2 { Text(detail).foregroundStyle(LHTheme.secondaryText) }
                    Text(duration(item.1)).monospacedDigit().frame(minWidth: 64, alignment: .trailing)
                }.font(.system(size: 13))
            }
        }
    }

    private func duration(_ seconds: Double) -> String { GoalongAnalyticsFormatting.duration(seconds) }
}
#endif
