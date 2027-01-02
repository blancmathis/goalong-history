#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Réglages › « Plan et rappels » of the new interface: what was mixed with the plan, set once. The moments themselves are
/// in « Calendrier » and « Ta journée ».
struct CalendarPlanSettings: View {
    @ObservedObject var controller: ConcentrationController
    @State private var error: String?
    /// The repeated day just taken out: one click gives it back.
    @State private var stopped: FocusAgenda?

    private var guide: FocusDayGuideSettings { controller.settings.dayGuideSettings }
    private var agenda: FocusAgenda { controller.plan.agenda ?? controller.settings.agendaTemplate ?? FocusAgenda(timeZoneID: TimeZone.current.identifier) }
    private var adjusts: Bool { guide.enabled && agenda.autoAdjust }
    private var repeats: Bool { controller.settings.agendaTemplate != nil }
    private var scope: String { repeats ? "Aujourd’hui et les jours suivants." : "Pour aujourd’hui." }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toggle("Rappels de ta journée", "Un petit message quand un moment arrive.", guide.enabled && guide.remindersEnabled, "plan-reminders") { value in
                guided { $0.remindersEnabled = value; if value { $0.enabled = true } }
            }
            if guide.enabled, guide.remindersEnabled {
                HomeLine()
                toggle("Pour tous les moments", "Sinon, seulement ceux où tu choisis un rappel. \(scope)", agenda.guided, "plan-guided") { value in change { $0.guided = value } }
                HomeLine()
                row("Rappels par jour, au plus", scope) {
                    Stepper("\(agenda.reminderLimit)", value: Binding(get: { agenda.reminderLimit }, set: { value in change { $0.reminderLimit = value } }), in: 1...32)
                        .monospacedDigit().accessibilityLabel("Rappels par jour, au plus")
                }
                HomeLine()
                toggle("Heures calmes", "Aucun rappel entre ces deux heures.", guide.quietStartMinute != nil, "plan-quiet") { value in
                    guided { $0.quietStartMinute = value ? 22 * 60 : nil; $0.quietEndMinute = value ? 8 * 60 : nil }
                }
                if let start = guide.quietStartMinute, let end = guide.quietEndMinute {
                    HStack(spacing: 10) {
                        time("De", start) { value in guided { $0.quietStartMinute = value } }
                        time("À", end) { value in guided { $0.quietEndMinute = value } }
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, 12)
                }
            }
            HomeLine()
            toggle("Décaler la suite quand tu prends du retard", "Les moments placés par toi à une heure précise ne bougent pas. \(scope)", adjusts, "plan-adjust") { value in
                change { $0.autoAdjust = value }
                // Nothing moves while the guided day is off: it comes on too, without bringing reminders nobody asked for.
                if value, !guide.enabled { guided { $0.enabled = true; $0.remindersEnabled = false } }
            }
            if adjusts {
                HStack(spacing: 10) {
                    time("Placer de", agenda.startMinute) { value in change { $0.startMinute = value } }
                    time("à", agenda.endMinute % 1_440) { value in change { $0.endMinute = value == 0 ? 1_440 : value } }
                    Stepper("\(agenda.bufferMinutes) min entre deux", value: Binding(get: { agenda.bufferMinutes }, set: { value in change { $0.bufferMinutes = value } }),
                            in: 0...60, step: 5).monospacedDigit().fixedSize()
                    if agenda.startMinute == 0, agenda.endMinute == 1_440 { Text("Toute la journée").homeText(12, HomeTheme.soft) }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 10)
            }
            if controller.plan.agenda != nil {
                HStack(spacing: 14) {
                    Button("Décaler maintenant") { attempt { try controller.reflowDayPlan() } }.buttonStyle(HomeLinkButtonStyle())
                    if controller.plan.previousAgenda != nil {
                        Button("Annuler le dernier décalage") { attempt { try controller.undoDayAdjustment() } }.buttonStyle(HomeLinkButtonStyle())
                    }
                }
                .padding(.bottom, 10)
            }
            HomeLine()
            row("Journée type", repeats ? "Des moments reviennent chaque jour." : stopped != nil ? "Elle ne revient plus." : "Refaire chaque jour les moments d’aujourd’hui.") {
                if repeats {
                    Button("Ne plus répéter") { attempt { let old = controller.settings.agendaTemplate; try controller.updateAgendaTemplate(nil); stopped = old } }
                        .buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("plan-repeat-stop")
                } else if let old = stopped {
                    Button("Annuler") { attempt { try controller.updateAgendaTemplate(old); stopped = nil } }.buttonStyle(HomeSecondaryButtonStyle())
                } else {
                    Button("Répéter") { if let today = controller.plan.agenda { attempt { try controller.updateAgendaTemplate(today.repeatableTemplate) } } }
                        .buttonStyle(HomeSecondaryButtonStyle()).disabled(controller.plan.agenda?.slots.isEmpty ?? true).accessibilityIdentifier("plan-repeat")
                }
            }
            HomeLine()
            toggle("Dire à Jev ce que tu fais", "Pendant une séance, Jev reçoit l’action en cours.", controller.settings.usePlanContext == true, "plan-jev") { value in
                attempt { var next = controller.settings; next.usePlanContext = value; try controller.updateSettings(next) }
            }
            if let error { Text(error).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
        }
    }

    private func row<Content: View>(_ title: String, _ detail: String, @ViewBuilder _ control: () -> Content) -> some View {
        HStack(spacing: 14) { SettingsRowText(title: title, detail: detail); Spacer(minLength: 0); control() }.padding(.vertical, 11)
    }
    private func toggle(_ title: String, _ detail: String, _ isOn: Bool, _ id: String, _ set: @escaping (Bool) -> Void) -> some View {
        row(title, detail) {
            Toggle(title, isOn: Binding(get: { isOn }, set: set)).toggleStyle(.goalongSwitchOnly).controlSize(.small).accessibilityIdentifier(id)
        }
    }
    private static let plainDay = Calendar.current.date(from: DateComponents(year: 2_024, month: 1, day: 10)) ?? Date(timeIntervalSinceReferenceDate: 0)
    private func time(_ name: String, _ minute: Int, _ set: @escaping (Int) -> Void) -> some View {
        DatePicker(name, selection: Binding(get: { Self.plainDay.addingTimeInterval(Double(minute) * 60) }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            set((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }), displayedComponents: .hourAndMinute).datePickerStyle(.stepperField).fixedSize()
    }
    private func attempt(_ work: () throws -> Void) { do { try work(); error = nil } catch { self.error = FocusUIError.message(error) } }
    private func guided(_ work: (inout FocusDayGuideSettings) -> Void) {
        attempt { var next = guide; work(&next); try controller.updateDayGuideSettings(next) }
    }
    /// Today, and the repeated day when there is one.
    private func change(_ work: (inout FocusAgenda) -> Void) {
        attempt {
            var plan = controller.plan, today = agenda
            work(&today); plan.agenda = today
            if var template = controller.settings.agendaTemplate { work(&template); try controller.updateAgendaTemplate(template) }
            try controller.applyDayPlan(plan, expectedRevision: controller.plan.effectiveRevision, reason: "Réglage de la journée")
        }
    }
}
#endif
