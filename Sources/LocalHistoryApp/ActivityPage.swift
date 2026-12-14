#if os(macOS)
    import LocalHistoryCore
    import SwiftUI

    struct ActivityPage: View {
        let model: DashboardViewModel
        // The history header already observes navigation. The timeline only needs its chosen day.
        private let day: Date
        @ObservedObject var snapshotStore: DashboardSnapshotStore
        @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
        @StateObject var computerHistoryModel = ComputerHistoryPageModel()
        @AppStorage(ActivityAnalysisPreferences.richContextEnabledKey)
        var richContextEnabled = false

        init(model: DashboardViewModel, day: Date) {
            self.model = model
            self.day = day
            _snapshotStore = ObservedObject(wrappedValue: model.snapshotStore)
        }

        var body: some View {
            SourceAccessGate(capability: .localComputerHistory) { pageBody }
        }

        private var pageBody: some View {
            VStack(alignment: .leading, spacing: 16) {
                Group {
                    if !consents.isEnabled(.localComputerHistory) {
                        ComputerHistoryActivationCard(model: model)
                    } else {
                        ComputerHistoryPage(
                            model: computerHistoryModel,
                            day: day,
                            snapshot: snapshotStore.snapshot,
                            snapshotGeneration: snapshotStore.snapshotGeneration,
                            isSnapshotLoading: snapshotStore.isRefreshing,
                            fullContextEnabled: richContextEnabled,
                            openSourceJSON: model.revealTodayJSON,
                            runtimeStore: model.runtimeStore
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, LHTheme.pageInset)
            .padding(.top, 18)
            .padding(.bottom, 22)
            .background(LHTheme.pageBackground)
            .onAppearWhenShown {
                refreshVisibleAnalysis(day: day)
            }
            .onChange(of: day) { day in
                refreshVisibleAnalysis(day: day)
            }
            .onChange(of: consents.document) { _ in
                refreshVisibleAnalysis(day: day)
            }
            .onChange(of: richContextEnabled) { _ in
                ActivityAnalysisRuntime.shared.richContextPreferenceDidChange()
            }
            .onChange(of: snapshotStore.historyDeletionGeneration) { _ in
                refreshVisibleAnalysis(day: day, forceRebuild: true)
            }
        }

        private func refreshVisibleAnalysis(day: Date, forceRebuild: Bool = false) {
            guard consents.isEnabled(.localComputerHistory) else { return }
            computerHistoryModel.refresh(day: day, forceRebuild: forceRebuild)
        }
    }
#endif
