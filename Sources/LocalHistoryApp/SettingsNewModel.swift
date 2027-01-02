#if os(macOS)
import Foundation
import LocalHistoryCore

/// The eight parts of Réglages in the new interface, in the order of the mock-up.
enum SettingsFold: String, CaseIterable, Identifiable {
    case extras, records, leaves, work, blocking, comfort, data, mac
    var id: String { rawValue }

    var title: String {
        switch self {
        case .extras: return "Pages en plus"
        case .records: return "Ce que Goalong enregistre"
        case .leaves: return "Ce qui sort de ce Mac"
        case .work: return "Travail et concentration"
        case .blocking: return "Blocage et surveillance"
        case .comfort: return "Affichage"
        // « Export et sauvegardes » once the app can make a backup.
        case .data: return "Export"
        case .mac: return "Ce Mac"
        }
    }

    var rows: [SettingsRow] { SettingsRow.allCases.filter { $0.fold == self } }
}

/// One line of the page. Every function of the former Réglages is on a line, or in the sheet a line opens: `words` names
/// them all, so the search finds each of them.
enum SettingsRow: String, CaseIterable {
    case appearance
    case training, food, breathe, sounds, screen, practices
    case recording, typing, windowTitles, browserURLs, exclusions, idle, sources, health, details, privacy
    case together, chatGPT, jev
    case definition, start, plan, commitments, past, guidance
    case surveillance, words, level, browsers, passwords, redSafety, modules
    case motion, newInterface
    case exportActivity, signedFile, dayFile, dataFolder
    case permissions, updates, automaticUpdates, retention, storage, soundFiles, welcome, login, background, account
    case phone

    /// Nil = always on the page: « Apparence » and « Téléphone ».
    var fold: SettingsFold? {
        switch self {
        case .appearance, .phone: return nil
        case .recording, .typing, .windowTitles, .browserURLs, .exclusions, .idle, .sources, .health, .details, .privacy: return .records
        case .together, .chatGPT, .jev: return .leaves
        case .definition, .start, .plan, .commitments, .past, .guidance: return .work
        case .surveillance, .words, .level, .browsers, .passwords, .redSafety, .modules: return .blocking
        case .motion, .newInterface: return .comfort
        case .exportActivity, .signedFile, .dayFile, .dataFolder: return .data
        case .permissions, .updates, .automaticUpdates, .retention, .storage, .soundFiles, .welcome, .login, .background, .account: return .mac
        // « Pages en plus » : the lines of `ExtraPage.all`.
        default: return .extras
        }
    }

    /// The sheet of `SettingsWorkFold` a line opens.
    var workPart: SettingsWorkPart? {
        switch self {
        case .surveillance: return .jev
        case .start, .plan, .commitments, .past, .words, .level, .passwords, .redSafety: return SettingsWorkPart(rawValue: rawValue)
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .appearance: return "Apparence"
        case .recording: return "Enregistrement"
        case .typing: return "Activité au clavier"
        case .windowTitles: return "Titres des fenêtres"
        case .browserURLs: return "Adresses des pages"
        case .exclusions: return "Jamais enregistré"
        case .idle: return "Détecter mon absence"
        case .sources: return "Appareils et calendrier"
        case .details: return "Autres détails enregistrés"
        case .privacy: return "Confidentialité avancée"
        case .together: return "Together"
        case .chatGPT: return "ChatGPT"
        case .jev: return "Jev"
        case .definition: return "Ce qui compte comme travail"
        case .start, .plan, .commitments, .past, .surveillance, .words, .level, .passwords, .redSafety: return workPart?.title ?? ""
        case .browsers: return "Navigateurs pris en charge"
        case .modules: return "Allumer ou éteindre le blocage"
        case .guidance: return "Consignes pour ton bilan"
        case .motion: return "Animations"
        case .newInterface: return "Nouvelle interface"
        case .exportActivity: return "Exporter l’activité"
        case .signedFile: return "Fichier signé"
        case .health: return "Santé d’Apple"
        case .dayFile: return "Fichier du jour"
        case .dataFolder: return "Dossier des données"
        case .permissions: return "Autorisations macOS"
        case .updates: return "Mises à jour"
        case .automaticUpdates: return "Rechercher automatiquement"
        case .retention: return "Conserver l’historique"
        case .storage: return "Stockage sur ce Mac"
        case .soundFiles: return "Sons téléchargés"
        case .welcome: return "Revoir le démarrage"
        case .login: return "Ouvrir à la connexion"
        case .background: return "Garder Goalong actif en arrière-plan"
        case .account: return "Compte et outils"
        case .phone: return "Téléphone"
        default: return ExtraPage.of(self)?.title ?? ""
        }
    }

    /// The words of the line and of its sheet, and the usual synonyms. Not shown.
    var words: String {
        switch self {
        case .appearance: return "thème clair sombre nuit mode couleurs affichage comme le mac système"
        case .recording: return "enregistrer mon activité suivi tout suspendre reprendre réparer pause arrêter éteindre activer activité sensible confidentiel historique"
        case .typing: return "frappe clavier rythme touches texte"
        case .windowTitles: return "titre fenêtre document fichier"
        case .browserURLs: return "adresse url site page navigateur web lien"
        case .exclusions: return "apps et sites suivi exclure exclusion exclue ignorer masquer application domaine navigateur banque mots de passe règles autoriser filtre"
        case .idle: return "inactivité présence absence délai sans interaction minutes écran allumé appels vidéo réunion lecture"
        case .sources: return "autres sources autoriser temps d’écran apple iphone conversations ia locales dossiers développement git projets agenda rappels calendrier événements accès"
        case .details: return "clics souris défilement raccourcis libellés boutons appels micro caméra texte affiché interactions enregistrement complet"
        case .privacy: return "fenêtres privées navigation privée incognito paramètres url adresses masquer valeurs"
        case .together: return "site goalong envoyer envoi quotidien fréquence partager partage journée synchroniser compte aperçu cercles bilan relu demande du site analyser"
        case .chatGPT: return "analyse bilan ia autoriser analyses automatique hier données masquer des noms remplacement pseudonyme aperçu compte codex connexion envoi"
        case .jev: return "surveillance distraction typesafe envoi rappels activer autoriser temps réel"
        case .definition: return "travail définition classement classer reclasser corriger verdict projet objectif productif comprendre mon travail ce qui part"
        case .start: return "séance pomodoro concentration démarrer lancer minuteur blocage ponctuel tout le mac"
        case .plan: return "plan du jour journée guidée guide de la journée coach programme agenda actions notification notifications rappels matin soir bilan concentration son"
        case .commitments: return "limites engagements ratés permis jokers heures semaine fin de journée série"
        case .past: return "séances préparées passées relancer bilan du soir revue"
        case .surveillance: return "réglages de jev clé api paliers rappels voile position vérifications distraction pause rappel notification notifications"
        case .words: return "exemples distraction hors travail suggestions"
        case .level: return "protection garde service relance fermeture forcée contournable difficulté désinstaller"
        case .browsers: return "safari chrome arc firefox navigateur sites bloqués"
        case .passwords: return "mot de passe changer supprimer choisir verrou"
        case .redSafety: return "écran rouge secours raccourci urgence ouverture de session filtre luminosité du filtre"
        case .modules: return "module modules blocage et séances allumer éteindre désactiver garde-fous supprimer données des séances"
        case .guidance: return "consignes bilan personnaliser prompt ton omettre écrire agent et confort"
        case .motion: return "mouvement réduire transitions affichage agent et confort"
        case .newInterface: return "ancienne interface revenir accueil menu affichage agent et confort"
        case .exportActivity: return "export exporter sauvegarde sauvegarder csv tableur excel numbers totaux apps sites"
        case .signedFile: return "export signature signé vérifiable partager preuve transmettre"
        case .health: return "apple santé sommeil importer récupération"
        case .dayFile: return "journal d’origine json fichier jour ouvrir"
        case .dataFolder: return "dossier finder fichiers données ouvrir sauvegarde sauvegarder copie"
        case .permissions: return "accès accessibilité surveillance de l’entrée accès complet au disque permission autoriser réparer rétablir problème diagnostic"
        case .updates: return "version mise à jour installer vérifier build perso nouveautés histoire"
        case .automaticUpdates: return "mise à jour automatique vérification"
        case .retention: return "conservation modifier garder durée mois ancien effacer automatiquement supprimer preuves type de donnée"
        case .storage: return "espace disque libre partie effacer supprimer vider historique mémoire place taille"
        case .soundFiles: return "musique son ambiance paquet télécharger supprimer effacer espace disque place taille orchestre textures micro"
        case .welcome: return "premier lancement recommencer prise en main présentation premiers pas tutoriel accueil fichier json sauvegarde importer mettre en place"
        case .login: return "démarrage démarrer ouvrir goalong ouverture de session login automatique"
        case .background: return "arrière-plan quitter fermer fenêtre actif interruption"
        case .account: return "mon compte relier déconnecter signaler un problème bug aide support rapport cli terminal agents commandes diagnostics preuves journaux heure du problème fichier de configuration json mode développeur outils avancé"
        case .phone: return "iphone android mobile jumeler appairer"
        default: return ExtraPage.of(self)?.words ?? ""
        }
    }

    /// While config.json is unreadable, nothing may be saved over it: these lines never write it.
    var worksWithUnreadableConfig: Bool {
        switch self {
        case .appearance, .phone, .recording, .jev, .motion, .newInterface, .updates, .soundFiles, .login, .background, .account: return true
        case .modules, .guidance: return false
        case _ where fold == .extras: if case .key? = ExtraPage.of(self)?.choice { return true } else { return false }
        default: return fold == .work || fold == .blocking
        }
    }

    /// The lines this Mac has, from what is installed or offered.
    static func offered(newInterface: Bool = GoalongNewInterface.isOffered()) -> [SettingsRow] { allCases.filter { $0 != .newInterface || newInterface } }

    var entry: SettingsSearchEntry {
        .init(id: rawValue, kind: .setting, path: [fold?.title].compactMap { $0 }, title: title, words: words, symbol: "", pane: nil)
    }

    /// The lines a query leaves on the page. Nil = nothing typed: every line.
    static func search(_ query: String, in rows: [SettingsRow] = offered()) -> Set<SettingsRow>? {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        // « Effacer une partie de l’historique »: the small words do not choose a line.
        let words = query.split { $0.isWhitespace || $0.isPunctuation }.map(String.init).filter { !small.contains($0.lowercased()) }
        let asked = words.isEmpty ? query : words.joined(separator: " ")
        return Set(SettingsSearchIndex.search(asked, in: rows.map(\.entry)).compactMap { SettingsRow(rawValue: $0.id) })
    }
    /// What to say when nothing answers and the app knows why.
    static func note(_ query: String) -> String? {
        let asked = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return ["langue", "language", "anglais", "english", "espagnol"].contains(where: asked.contains) ? "Goalong n’existe qu’en français pour l’instant." : nil
    }
    private static let small: Set<String> = ["l", "d", "m", "n", "s", "j", "le", "la", "les", "un", "une", "des", "de", "du", "à", "au", "aux", "et", "ou", "en", "pour", "par", "mon", "ma", "mes"]
}

/// What the search leaves on the page.
struct SettingsFilter: Equatable {
    var found: Set<SettingsRow>?
    var searching: Bool { found != nil }
    func shows(_ row: SettingsRow) -> Bool { found?.contains(row) ?? true }
    func shows(_ rows: [SettingsRow]) -> Bool { rows.contains(where: shows) }
    func shows(_ fold: SettingsFold) -> Bool { shows(fold.rows) }
    /// The first line of a group has no line above it; while searching, only the first one left has none.
    /// The titles of the groups go while searching.
    func first(_ row: SettingsRow, _ first: Bool = false) -> Bool {
        guard let found, let fold = row.fold else { return first }
        return fold.rows.first(where: found.contains) == row
    }
}

/// The sheets of the page.
enum SettingsSheet: Identifiable, Equatable {
    case pause, exclusions, details, privacy
    case together, chatGPT, analysis(tab: Int), shareReport, siteRequest
    case definition, modules, work(SettingsWorkPart)
    case guidance
    case export, health
    case permissions, access, keep(days: Int), retentionByType, deletion, account, tools

    var id: String {
        switch self {
        case .analysis(let tab): return "analysis-\(tab)"
        case .work(let part): return "work-\(part.rawValue)"
        case .keep(let days): return "keep-\(days)"
        default: return String(describing: self)
        }
    }
}

/// Where an address of the former Réglages leads. The other pages keep asking for a `SettingsPane`: none of their
/// buttons leads nowhere.
struct SettingsAddress: Equatable {
    var fold: SettingsFold
    var sheet: SettingsSheet?

    init?(_ pane: SettingsPane) {
        switch pane {
        case .home: return nil
        case .recording: (fold, sheet) = (.records, nil)
        case .applications: (fold, sheet) = (.records, .exclusions)
        case .connections: (fold, sheet) = (.leaves, nil)
        case .website: (fold, sheet) = (.leaves, .together)
        case .chatGPT: (fold, sheet) = (.leaves, .chatGPT)
        case .work: (fold, sheet) = (.work, .definition)
        case .modules: (fold, sheet) = (.blocking, .modules)
        case .permissions: (fold, sheet) = (.mac, .permissions)
        case .storage: (fold, sheet) = (.mac, nil)
        case .advanced: (fold, sheet) = (.mac, .tools)
        case .tools: (fold, sheet) = (.data, nil)
        }
    }
}

/// « Conserver l’historique »: three durations over the seven of the app.
enum SettingsRetention: Int, CaseIterable {
    case quarter = 90, year = 365, forever = 0

    var title: String {
        switch self {
        case .quarter: return "3 mois"
        case .year: return "12 mois"
        case .forever: return "Toujours"
        }
    }

    /// What the short choice sets. The totals of each day stay, and the proofs are never in it.
    static let covered: [HistoryDataClass] = [.detailedEvents, .semanticSnapshots, .memories, .analysisCaches]

    /// Nil = the durations are mixed: no button is lit, the line says « Personnalisé ».
    static func current(_ policy: HistoryRetentionPolicy, cleans: Bool) -> Self? {
        guard cleans else { return .forever }
        let days = Set(covered.map { policy.duration(for: $0).days })
        guard days.count == 1, let one = days.first else { return nil }
        guard policy.duration(for: .activitySummaries).days == nil, !policy.includesProofExpiry else { return nil }
        return one.flatMap(Self.init(rawValue:)) ?? (one == nil ? .forever : nil)
    }

    /// The same policy with this duration. The proofs keep the duration they had.
    func applied(to policy: HistoryRetentionPolicy) -> HistoryRetentionPolicy {
        var next = policy
        for kind in Self.covered { next.setDuration(RetentionDuration(days: rawValue), for: kind) }
        next.setDuration(RetentionDuration(days: 0), for: .activitySummaries)
        return next
    }
}

#endif
