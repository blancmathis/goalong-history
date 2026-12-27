#if os(macOS)
import SwiftUI

/// Accueil: Otto says one thing, the answers are at his right. Then what the answer changed.
struct HomeOttoQuestion: View {
    @ObservedObject var center: OttoQuestions
    let onYes: () -> Void
    let onNo: () -> Void
    let onUndo: () -> Void
    @State private var whyIsOpen = false

    static func hasSomething(_ center: OttoQuestions) -> Bool { center.question != nil || center.reply != nil }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            HomeOtto(width: 72).foregroundStyle(HomeTheme.ink)
            VStack(alignment: .leading, spacing: 3) {
                if let question = center.question {
                    Text(question.line).homeText(16.5, .medium, tracking: -0.2, HomeTheme.strong)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(question.ask).homeText(14, HomeTheme.body)
                        Button("Pourquoi ?") { whyIsOpen.toggle() }.buttonStyle(HomeLinkButtonStyle())
                            .accessibilityHint(question.why).accessibilityIdentifier("home-question-why")
                    }
                    if whyIsOpen { Text(question.why).homeText(13, HomeTheme.soft) }
                } else if let reply = center.reply {
                    Text(reply.text).homeText(16.5, .medium, tracking: -0.2, HomeTheme.strong)
                }
                if let problem = center.problem { Text(problem).homeText(12, HomeTheme.error).padding(.top, 3) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let question = center.question {
                HStack(spacing: 8) {
                    Button(question.yes, action: onYes).accessibilityIdentifier("home-question-yes")
                    Button(question.no, action: onNo).accessibilityIdentifier("home-question-no")
                }
                .buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityElement(children: .contain).accessibilityLabel(question.ask)
            } else if center.reply?.undo != nil {
                Button("Annuler", action: onUndo).buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("home-question-undo")
            }
        }
        .padding(.top, 12).padding(.bottom, 10)
        .onChange(of: center.question?.id) { _ in whyIsOpen = false }
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-question")
    }
}

/// The menu bar, main room: the question in one line. A click opens it.
struct MenuBarAskedRow: View {
    let question: OttoQuestion
    let action: () -> Void
    var body: some View {
        MenuBarBlock {
            Button(action: action) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(question.ask).homeText(15, .semibold, HomeTheme.ink).lineLimit(1)
                        Text(question.line).homeText(13, HomeTheme.soft).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    MenuBarChevron()
                }
            }
            .buttonStyle(MenuBarLineButtonStyle()).accessibilityElement(children: .combine).accessibilityIdentifier("menubar-question")
        }
    }
}

/// The question alone, its answers, then what changed.
struct MenuBarAskRoom: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject var center: OttoQuestions
    @State private var whyIsOpen = false

    var body: some View {
        VStack(spacing: 0) {
            MenuBarRoomHead(title: "Question") { model.show(.main) }
            HomeOtto(width: 108).foregroundStyle(HomeTheme.ink).padding(.top, 26)
            if let question = center.question { ask(question) } else { told }
            if let problem = center.problem {
                Text(problem).homeText(13, HomeTheme.error).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity).padding(MenuBarNewPanel.margin)
        .onChange(of: center.question?.id) { _ in whyIsOpen = false }
    }

    @ViewBuilder private func ask(_ question: OttoQuestion) -> some View {
        title(question.ask).padding(.top, 20)
        Text(question.line).homeText(14, HomeTheme.soft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        VStack(spacing: 8) {
            Button(question.yes, action: model.answerYes).buttonStyle(MenuBarBigButtonStyle(soft: true)).accessibilityIdentifier("menubar-question-yes")
            Button(question.no, action: model.answerNo).buttonStyle(MenuBarBigButtonStyle(soft: true)).accessibilityIdentifier("menubar-question-no")
        }
        .padding(.top, 26)
        if whyIsOpen {
            Text(question.why).homeText(13, HomeTheme.soft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.top, 18)
        } else {
            Button("Pourquoi je demande") { whyIsOpen = true }.buttonStyle(MenuBarHushButtonStyle()).padding(.top, 14)
                .accessibilityIdentifier("menubar-question-why")
        }
    }

    @ViewBuilder private var told: some View {
        title(center.reply?.text ?? "C’est tout pour l’instant.").padding(.top, 20)
        Button("Retour") { model.show(.main) }.buttonStyle(MenuBarBigButtonStyle(soft: true)).keyboardShortcut(.defaultAction).padding(.top, 26)
        if center.reply?.undo != nil {
            Button("Annuler", action: model.undoAnswer).buttonStyle(MenuBarHushButtonStyle()).padding(.top, 12).accessibilityIdentifier("menubar-question-undo")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).homeText(23, .semibold, tracking: -0.3, HomeTheme.ink).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}
#endif
