#if os(macOS)
import Foundation
import LocalHistoryQueryCLI

/// T-mobile D1: one page of the phone's app. A new page is one file with one type of this protocol, and one line in
/// `PhoneLinkV2.standardPages`: its route, its tag in `/v2/now` and its `capability` follow.
@MainActor protocol PhoneLinkV2Page: AnyObject {
    /// `goals`: the route `/v2/goals`, the tag and the capability.
    var name: String { get }
    var right: PhoneLinkRight { get }
    /// The page as it stands. Copy the state here, compute off the main thread, answer in less than a second
    /// (`.reading` when it takes longer). A counter that runs by itself must not be in it. Throws `PhoneLinkRefusal`.
    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto
    /// The actions this page answers. Each one needs its sample in `PhoneLinkV2LockTests`.
    var actions: [PhoneLinkActionType] { get }
}
extension PhoneLinkV2Page {
    var actions: [PhoneLinkActionType] { [] }
}

/// What one phone asks of a page, with what the member lets it have.
struct PhoneLinkAsk {
    let query: [String: String]
    let device: PhoneLinkDevice
    /// The rights of this device now. A page that holds more than its own right needs looks here.
    let sharing: PhoneLinkSharing
    /// False for the tags of `/v2/now`: the reads start, nobody waits for them.
    let waits: Bool

    /// A parameter that is a whole number of this list, `standard` when absent.
    func number(_ name: String, _ standard: Int, in allowed: (Int) -> Bool) throws -> Int {
        guard let text = query[name] else { return standard }
        guard let value = Int(text), allowed(value) else { throw PhoneLinkRefusal(.badRequest, "Paramètre \(name) invalide.") }
        return value
    }
    func day(_ name: String, _ standard: HabitDay, in allowed: ClosedRange<Int>) throws -> HabitDay {
        guard let text = query[name] else { return standard }
        guard let value = HabitDay(key: text), allowed.contains(value - standard) else { throw PhoneLinkRefusal(.badRequest, "Paramètre \(name) invalide.") }
        return value
    }
}

/// A read or an action that is refused, in the v1's form (`error`, `message` and more fields).
struct PhoneLinkRefusal: Error {
    let code: PhoneLinkErrorCode
    let message: String
    var extra: [String: Any] = [:]
    init(_ code: PhoneLinkErrorCode, _ message: String, extra: [String: Any] = [:]) { self.code = code; self.message = message; self.extra = extra }
    var response: PhoneLinkResponse { .error(code, message, extra: extra) }
}

/// The routes `/v2/`: same listeners, same token and same limits as the v1, which stays whole.
@MainActor final class PhoneLinkV2 {
    /// Every page served. D2, D3: one line each.
    static func standardPages(_ environment: PhoneLinkService.Environment) -> [any PhoneLinkV2Page] {
        [PhoneLinkHomePage(environment),
         PhoneLinkCalendarPage(environment),
         PhoneLinkGoalsPage(center: environment.goals, blocking: environment.blocking, clock: environment.wallClock, undos: environment.undos),
         PhoneLinkHabitsPage(environment),
         PhoneLinkJournalPage(environment),
         PhoneLinkTrendsPage(environment),
         PhoneLinkBlockingPage(environment),
         PhoneLinkFocusPage(environment),
         PhoneLinkCheckinsPage(environment),
         PhoneLinkSettingsPage(environment)]
    }

    let pages: [any PhoneLinkV2Page]
    let actions: PhoneLinkActions
    private let loop: PhoneLinkNow
    private let environment: PhoneLinkService.Environment

    init(environment: PhoneLinkService.Environment, journal: URL?) {
        self.environment = environment
        pages = environment.pages(environment)
        loop = PhoneLinkNow(environment: environment)
        // `{actionId}`: what a phone did within ten minutes, when nothing changed since.
        let undo = PhoneLinkActionType(name: "action.undo", right: .app, keeps: nil) { try environment.undos.undo($0.uuid("actionId"), at: environment.wallClock()) }
        actions = PhoneLinkActions(types: pages.flatMap(\.actions) + PhoneLinkOttoActions.types(environment) + PhoneLinkRunActions.types(environment) + [undo], journal: journal, clock: environment.wallClock, timeZone: environment.timeZone)
    }

    /// The two fields `GET /v1/status` and `POST /v1/pair` gained: only what answers for this device.
    func versions(platform: String) -> [String: Any] {
        guard platform != "web" else { return ["apiVersions": [1], "capabilities": [String]()] }
        let types = actions.types.keys.sorted()
        return ["apiVersions": [1, 2], "capabilities": pages.map(\.name) + [PhoneLinkRunActions.capability] + (types.isEmpty ? [] : ["actions"] + types + Self.widened)]
    }
    /// What an older Mac would ignore and answer « applied » to all the same: the phone waits for these names (contract §5 ter).
    static let widened = ["checkin.late", "goal.past", "habit.created"]

    /// `current`: the device as the Mac knows it now (removed, or its rights changed, while a page was computed).
    func answer(_ request: PhoneLinkRequest, device: PhoneLinkDevice, current: () -> PhoneLinkDevice?) async -> PhoneLinkResponse {
        guard device.speaksV2 else { return .error(.locked, "Un navigateur reste à la page simple : utilisez l’app Goalong du téléphone.") }
        let name = String(request.path.dropFirst("/v2/".count))
        if request.method == "POST", name == "actions" {
            let response = await actions.answer(request, device: device) { await self.tag($0, device: device) }
            return current() == nil ? Self.unlinked : response
        }
        guard request.method == "GET" else { return .error(.notFound, "Route inconnue.") }
        let page = pages.first { $0.name == name }
        guard name == "now" || page != nil else { return .error(.notFound, "Route inconnue.") }
        var device = device
        // The rights are read again after each computation: when one of them changed meanwhile, the page is made again
        // with the new ones, and nothing made with the old ones leaves.
        for _ in 0..<3 {
            let photo: PhoneLinkPhoto
            do { if let page { photo = try await self.photo(page, request.query, device: device) } else { photo = await now(device) } }
            catch let refusal as PhoneLinkRefusal { return refusal.response }
            catch { return .error(.disabled, "Le Mac n’a pas pu lire cette page. Réessayez.") }
            guard let still = current() else { return Self.unlinked }
            if still.sharing == device.sharing { return photo.response(ifNoneMatch: request.headers["if-none-match"], zone: environment.timeZone()) }
            device = still
        }
        return denied.response(ifNoneMatch: nil, zone: environment.timeZone())
    }

    private func now(_ device: PhoneLinkDevice) async -> PhoneLinkPhoto {
        guard device.shares(.app) else { return denied }
        var tags: [String: String] = [:]
        for page in pages { tags[page.name] = await tag(page.name, device: device) }
        return loop.photo(device, tags: tags)
    }

    private static let unlinked = PhoneLinkResponse.error(.unauthorized, "Téléphone non relié, ou retiré sur le Mac : reliez-le de nouveau.")

    /// `waits`: false for a tag, which never waits for a long read.
    private func photo(_ page: any PhoneLinkV2Page, _ query: [String: String], device: PhoneLinkDevice, waits: Bool = true) async throws -> PhoneLinkPhoto {
        guard let sharing = device.sharing, device.shares(page.right) else { return denied }
        return try await page.photo(PhoneLinkAsk(query: query, device: device, sharing: sharing, waits: waits))
    }
    /// The tag of a page as `GET /v2/<name>` without parameters would give it.
    private func tag(_ name: String, device: PhoneLinkDevice) async -> String? {
        guard let page = pages.first(where: { $0.name == name }) else { return nil }
        return try? await photo(page, [:], device: device, waits: false).tag
    }
    private var denied: PhoneLinkPhoto { PhoneLinkPhoto(.denied, day: environment.day, asOf: environment.wallClock()) }
}

extension PhoneLinkService.Environment {
    /// Today on the Mac, as the blocks count it.
    @MainActor var day: String {
        if let day = blocking()?.todayUsage().day { return day }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone()
        return GoalongDeviceUsageFile.dayString(wallClock(), calendar: calendar)
    }
}
#endif
