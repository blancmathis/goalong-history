#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-portage: the logos that ship with the app.
@MainActor final class SiteLogosTests: XCTestCase {
    func testASiteFindsItsLogoAndAnotherOneDoesNot() {
        for (host, name) in ["youtube.com": "youtube", "www.youtube.com": "youtube", "m.youtube.com": "youtube", "youtu.be": "youtube",
                             "music.youtube.com": "youtube", "chess.com": "chess", "old.reddit.com": "reddit", "twitter.com": "x",
                             "mail.google.com": "gmail", "calendar.google.com": "gcal", "open.spotify.com": "spotify", "openai.com": "chatgpt"] {
            XCTAssertEqual(SiteLogos.name(for: host), name, host)
        }
        for host in ["notyoutube.com", "google.com", "docs.google.com", "youtube.com.exemple.fr", "lichess.org", "netbox.com", "com", ""] {
            XCTAssertNil(SiteLogos.name(for: host), host)
        }
    }

    func testEveryLogoIsItsSourceFileAndDraws() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LocalHistoryApp/SiteLogos", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".webp") }
        XCTAssertEqual(Set(files), Set(SiteLogoAssets.images.keys.map { $0 + ".webp" }), "run python3 scripts/generate_site_logos.py")
        XCTAssertEqual(Set(SiteLogoAssets.domains.values), Set(SiteLogoAssets.images.keys))
        for (name, text) in SiteLogoAssets.images {
            XCTAssertEqual(Data(base64Encoded: text), try Data(contentsOf: sources.appendingPathComponent(name + ".webp")), name)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(SiteLogos.image(named: name), name).size.width, 16, name)
        }
    }

    func testAListShowsEachLogoOnceAndPicturesFirst() {
        let list = BlockList(name: "Vidéo", sites: ["9gag.com", "youtube.com", "youtu.be", "chess.com"].map { BlockSiteRule(pattern: $0) })
        XCTAssertEqual(HomeListIcons.items([list]), [.site("youtube.com"), .site("chess.com"), .site("9gag.com")])
    }
}
#endif
