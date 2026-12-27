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
    func photo(_ query: [String: String]) async throws -> PhoneLinkPhoto
    /// The actions this page answers. Each one needs its sample in `PhoneLinkV2LockTests`.
    var actions: [PhoneLinkActionType] { get }
}
extension PhoneLinkV2Page {
    var actions: [PhoneLinkActionType] { [] }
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
        [PhoneLinkGoalsPage(center: environment.goals, blocking: environment.blocking, clock: environment.wallClock),
         PhoneLinkHomePage(environment),
         PhoneLinkCalendarPage(environment),
         PhoneLinkJournalPage(environment),
         PhoneLinkTrendsPage(environment)]
    }

    let pages: [any PhoneLinkV2Page]
    let actions: PhoneLinkActions
    private let now: PhoneLinkNow
    private let environment: PhoneLinkService.Environment

    init(environment: PhoneLinkService.Environment, journal: URL?) {
        self.environment = environment
        pages = environment.pages(environment)
        now = PhoneLinkNow(environment: environment)
        actions = PhoneLinkActions(types: pages.flatMap(\.actions), journal: journal, clock: environment.wallClock, timeZone: environment.timeZone)
    }

    /// The two fields `GET /v1/status` and `POST /v1/pair` gained: only what answers for this device.
    func versions(platform: String) -> [String: Any] {
        guard platform != "web" else { return ["apiVersions": [1], "capabilities": [String]()] }
        let types = actions.types.keys.sorted()
        return ["apiVersions": [1, 2], "capabilities": pages.map(\.name) + (types.isEmpty ? [] : ["actions"] + types)]
    }

    /// `current`: the device as the Mac knows it now (removed, or its rights changed, while a page was computed).
    func answer(_ request: PhoneLinkRequest, device: PhoneLinkDevice, current: () -> PhoneLinkDevice?) async -> PhoneLinkResponse {
        guard device.speaksV2 else { return .error(.locked, "Un navigateur reste à la page simple : utilisez l’app Goalong du téléphone.") }
        let name = String(request.path.dropFirst("/v2/".count))
        if request.method == "POST", name == "actions" {
            let response = await actions.answer(request, device: device) { await self.tag($0, device: device) }
            return current() == nil ? Self.unlinked : response
        }
        guard request.method == "GET" else { return .error(.notFound, "Route inconnue.") }
        let photo: PhoneLinkPhoto
        let right: PhoneLinkRight
        if name == "now" {
            right = .app
            if device.shares(.app) {
                var tags: [String: String] = [:]
                for page in pages { tags[page.name] = await tag(page.name, device: device) }
                photo = now.photo(device, tags: tags)
            } else { photo = denied }
        } else if let page = pages.first(where: { $0.name == name }) {
            right = page.right
            do { photo = try await self.photo(page, request.query, device: device) }
            catch let refusal as PhoneLinkRefusal { return refusal.response }
            catch { return .error(.disabled, "Le Mac n’a pas pu lire cette page. Réessayez.") }
        } else { return .error(.notFound, "Route inconnue.") }
        // Removed or switched off on the Mac while the page was computed: nothing leaves.
        guard let still = current() else { return Self.unlinked }
        let holdsOtherRights = name == "now" || pages.contains { $0.name == name && $0 is any PhoneLinkMeasuredPage }
        let kept = still.shares(right) && (!holdsOtherRights || still.sharing == device.sharing) ? photo : denied
        return kept.response(ifNoneMatch: request.headers["if-none-match"], zone: environment.timeZone())
    }

    private static let unlinked = PhoneLinkResponse.error(.unauthorized, "Téléphone non relié, ou retiré sur le Mac : reliez-le de nouveau.")

    /// `waits`: false for a tag, which never waits for a long read.
    private func photo(_ page: any PhoneLinkV2Page, _ query: [String: String], device: PhoneLinkDevice, waits: Bool = true) async throws -> PhoneLinkPhoto {
        guard let sharing = device.sharing, device.shares(page.right) else { return denied }
        guard let measured = page as? any PhoneLinkMeasuredPage else { return try await page.photo(query) }
        return try await measured.photo(PhoneLinkAsk(query: query, sharing: sharing, waits: waits))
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
