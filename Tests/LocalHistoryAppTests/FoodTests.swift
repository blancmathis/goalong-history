#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-portage C6: « Repas », what a sentence counts for and what it refuses to guess.
@MainActor final class FoodTests: XCTestCase {
    private var calendar: Calendar { var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "Europe/Paris")!; return value }
    /// Friday 17 July 2026.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 17) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 7, day: day, hour: hour, minute: minute))!
    }
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("food-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    /// « Riz blanc cuit 150 », one per food.
    private func counted(_ text: String) -> [String] { FoodReading(text).items.map { "\($0.food.name) \(Int($0.grams.rounded()))" } }

    // MARK: The table

    func testEveryLineOfTheTableIsRead() {
        XCTAssertEqual(FoodTable.all.count, FoodTable.text.split(separator: "\n").count)
        XCTAssertGreaterThan(FoodTable.all.count, 200)
        XCTAssertEqual(Set(FoodTable.all.map(\.code)).count, FoodTable.all.count)
        let names = FoodTable.all.flatMap(\.words)
        XCTAssertEqual(Set(names).count, names.count, "one name, one food: \(Dictionary(grouping: names) { $0 }.filter { $1.count > 1 }.keys)")
        for food in FoodTable.all {
            let values = food.per100
            XCTAssertTrue((0...900).contains(values.energy) && values.protein + values.carbs + values.fiber <= 100.5, food.name)
            XCTAssertTrue(food.portion > 0 && food.portion <= 400 && food.measures.values.allSatisfy { $0 > 0 }, food.name)
        }
        // Read again from the Ciqual file on 2026-12-26.
        XCTAssertEqual(FoodTable.all.first { $0.code == 13005 }?.per100, FoodValues(energy: 87.6, protein: 1.06, carbs: 19.7, fiber: 2.7))
        XCTAssertEqual(FoodTable.all.first { $0.code == 9104 }?.per100, FoodValues(energy: 155, protein: 3.15, carbs: 33.2, fiber: 1.4))
    }

    func testEveryNameOfTheTableFindsItsFood() {
        for line in FoodTable.text.split(separator: "\n") {
            let cells = line.split(separator: "|", omittingEmptySubsequences: false)
            for name in cells[8].split(separator: ",") {
                XCTAssertEqual(FoodReading(String(name)).items.map(\.food.name), [String(cells[1])], String(name))
                XCTAssertEqual(FoodReading(String(name)).unknown, [], String(name))
            }
        }
    }

    // MARK: A sentence

    func testASentenceIsCutInFoods() {
        XCTAssertEqual(counted("Flocons d’avoine, banane, yaourt"), ["Flocons d’avoine, secs 50", "Banane 120", "Yaourt nature 125"])
        XCTAssertEqual(counted("poulet riz et légumes"), ["Filet de poulet cuit 130", "Riz blanc cuit 150", "Légumes cuits 150"])
        XCTAssertEqual(counted("Pain au chocolat avec un café"), ["Pain au chocolat 70", "Café sans sucre 100"])
        XCTAssertEqual(counted("PATES A LA BOLOGNAISE"), ["Pâtes à la bolognaise 300"])
        XCTAssertEqual(counted("pâté, pâtes, pâte à tartiner"), ["Pâté de campagne 40", "Pâtes cuites 200", "Pâte à tartiner 15"])
        XCTAssertEqual(counted("steak-frites"), ["Steak de bœuf cuit 130", "Frites 150"])
        XCTAssertEqual(counted("pizza au thon"), ["Pizza 350"], "one pizza, not a pizza and a tin")
        XCTAssertEqual(counted("un burger frites coca"), ["Hamburger 200", "Frites 150", "Cola sucré 330"])
        XCTAssertEqual(counted("omelette de 2 œufs"), ["Omelette nature 120"])
        XCTAssertEqual(counted("omelette au jambon"), ["Omelette nature 120", "Jambon blanc 40"])
        XCTAssertEqual(counted("café sans sucre"), ["Café sans sucre 100"])
    }

    func testTheAmountIsTheOneThatIsWritten() {
        XCTAssertEqual(counted("2 œufs"), ["Œuf dur 100"])
        XCTAssertEqual(counted("trois bananes, un kiwi"), ["Banane 360", "Kiwi 80"])
        XCTAssertEqual(counted("150 g de riz"), ["Riz blanc cuit 150"]); XCTAssertFalse(FoodReading("150 g de riz").items[0].isUsual); XCTAssertTrue(FoodReading("riz").items[0].isUsual)
        XCTAssertEqual(counted("riz 220g, 1,5 kg de fraises"), ["Riz blanc cuit 220", "Fraises 1500"])
        XCTAssertEqual(counted("33 cl de bière, un demi litre de lait"), ["Bière 330", "Lait demi-écrémé 500"])
        XCTAssertEqual(counted("2 tranches de pain, 1 noix de beurre, une noix"), ["Pain 80", "Beurre 10", "Noix 5"])
        XCTAssertEqual(counted("une cuillère à soupe de miel, 2 cuillères à café de sucre"), ["Miel 15", "Sucre 10"])
        XCTAssertEqual(counted("la moitié d'une pizza, 1/2 avocat, une demi-baguette"), ["Pizza 175", "Avocat 70", "Baguette 125"])
        XCTAssertEqual(counted("2 tartines de beurre, 1 c. à s. d’huile d’olive"), ["Pain 80", "Beurre 10", "Huile d’olive 10"])
        XCTAssertEqual(counted("2 portions de frites"), ["Frites 300"])
        XCTAssertEqual(FoodReading("un verre de lait").items[0].weight, "200\u{00A0}ml")
    }

    func testWhatIsNotKnownIsSaidAndNotCounted() {
        let meal = FoodReading("2 œufs, kimchi")
        XCTAssertEqual(meal.items.map(\.food.name), ["Œuf dur"]); XCTAssertEqual(meal.unknown, ["kimchi"])
        XCTAssertEqual(FoodReading("poulet au curry").unknown, ["curry"])
        XCTAssertEqual(FoodReading("riz, 3 louches de lentilles").unknown, ["3 louches de lentilles"], "no weight for a ladle")
        XCTAssertEqual(FoodReading("4 riz").unknown, ["4 riz"]); XCTAssertEqual(FoodReading("un peu de beurre").unknown, ["un peu de beurre"])
        XCTAssertEqual(FoodReading("10 ml d'huile d'olive").unknown, ["10 ml d'huile d'olive"], "a millilitre of oil is not a gram")
        XCTAssertEqual(FoodReading("9 kg de riz").unknown, ["9 kg de riz"])
        XCTAssertEqual(FoodReading("Chou rouge").unknown, ["Chou rouge"])
        XCTAssertTrue(FoodReading("kimchi").items.isEmpty); XCTAssertEqual(FoodReading("kimchi").total, FoodValues())
        XCTAssertEqual(FoodReading(" , ").unknown, []); XCTAssertEqual(FoodReading("").unknown, [])
    }

    func testTheFiguresComeFromTheWeight() {
        let total = FoodReading("200 g de riz, 100 g de banane").total
        XCTAssertEqual(total.energy, 397.6, accuracy: 0.001); XCTAssertEqual(total.protein, 7.36, accuracy: 0.001)
        XCTAssertEqual(total.carbs, 86.1, accuracy: 0.001); XCTAssertEqual(total.fiber, 5.5, accuracy: 0.001)
    }

    // MARK: The day

    func testTheExampleOfTheFirstDayIsWhollyCounted() {
        var document = FoodDocument()
        document.meals = [FoodMeal(at: at(8), text: FoodPageContent.example)]
        let day = FoodDay(document, now: at(16), calendar: calendar)
        XCTAssertEqual(day.unknownCount, 0); XCTAssertGreaterThan(day.total.protein, 0)
    }

    func testADayHoldsItsOwnMealsAndTheLastCup() {
        var document = FoodDocument()
        document.meals = [FoodMeal(at: at(12, 45), text: "Riz"), FoodMeal(at: at(8, 25), text: "Banane, kimchi"), FoodMeal(at: at(23, 50, day: 16), text: "Pizza")]
        document.coffees = [at(8, 30), at(14), at(15, day: 16)]
        let day = FoodDay(document, now: at(16), calendar: calendar)
        XCTAssertEqual(day.lines.map(\.meal.text), ["Banane, kimchi", "Riz"]); XCTAssertEqual(day.unknownCount, 1); XCTAssertEqual(day.coffees.count, 2)
        XCTAssertFalse(day.lateCoffee, "14:00 is not after 14:00")
        XCTAssertEqual(day.total.energy, 87.6 * 1.2 + 155 * 1.5, accuracy: 0.001)
        document.coffees.append(at(14, 1)); XCTAssertTrue(FoodDay(document, now: at(16), calendar: calendar).lateCoffee)
        let next = FoodDay(document, now: at(0, 5, day: 18), calendar: calendar)
        XCTAssertTrue(next.lines.isEmpty && next.coffees.isEmpty); XCTAssertEqual(next.total, FoodValues()); XCTAssertFalse(next.lateCoffee)
    }

    func testTheWorkoutToComeAsksForWhatIsMissing() throws {
        func workout(_ name: String, metres: Int = 0) -> Workout { Workout(name: name, steps: [WorkoutStep(name: "a", sets: 1, goal: metres > 0 ? .metres(metres) : .seconds(60), restSeconds: 0)]) }
        let run = workout("Course 8 km"), empty = FoodDay(FoodDocument(), now: at(16), calendar: calendar)
        func advice(_ days: [Int: Workout], _ targets: FoodTargets = FoodTargets()) -> String? {
            FoodAdvice(empty, targets: targets, now: at(16), calendar: calendar, planned: { days[$0] })?.text
        }
        var targets = FoodTargets(); targets.protein = 120
        XCTAssertNil(advice([:])); XCTAssertNil(advice([5: run]), "today is under way"); XCTAssertNil(advice([6: workout("Renfo")])); XCTAssertNil(advice([1: run]))
        XCTAssertEqual(advice([6: run]), "Course 8 km demain. Mange des glucides ce soir.", "without a figure of the person, no figure")
        XCTAssertEqual(advice([6: run], targets), "Course 8 km demain. Il te manque environ 120 g de protéines aujourd’hui, puis des glucides ce soir.")
        XCTAssertEqual(advice([7: workout("Vallée", metres: 6_000)]), "Vallée dimanche. Mange des glucides demain soir.")
        // Closed once, it does not come back; a file of before still reads.
        let place = try folder(), journal = FoodJournal(folder: place)
        let shown = try XCTUnwrap(FoodAdvice(empty, targets: targets, now: at(16), calendar: calendar, planned: { $0 == 6 ? run : nil }))
        XCTAssertNil(journal.document.closedAdvice); journal.close(shown)
        XCTAssertEqual(FoodJournal(folder: place).document.closedAdvice, shown.id)
    }

    func testTheJournalKeepsWhatWasWritten() throws {
        let place = try folder(), journal = FoodJournal(folder: place)
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.appendingPathComponent("journal.json").path), "reading writes nothing")
        XCTAssertFalse(journal.add("   ", at: at(8))); XCTAssertTrue(journal.add(" flocons d’avoine ", at: at(8, 25).addingTimeInterval(0.4)))
        XCTAssertTrue(journal.add("kimchi", at: at(12)))
        let kimchi = try XCTUnwrap(journal.document.meals.last)
        XCTAssertTrue(journal.rewrite(kimchi.id, "100 g de chou-fleur"))
        let cup = try XCTUnwrap(journal.addCoffee(at: at(9).addingTimeInterval(0.7)))
        var targets = FoodTargets(); targets.protein = 120
        XCTAssertTrue(journal.set(targets))
        let again = FoodJournal(folder: place)
        XCTAssertEqual(again.document, journal.document); XCTAssertNil(again.problem)
        XCTAssertEqual(again.document.meals.map(\.text), ["Flocons d’avoine", "100 g de chou-fleur"]); XCTAssertEqual(again.document.meals.last?.at, at(12), "its hour stays")
        XCTAssertTrue(again.removeCoffee(cup)); XCTAssertTrue(again.document.coffees.isEmpty)
        let first = again.document.meals[0]
        XCTAssertTrue(again.remove(first.id)); XCTAssertEqual(again.document.meals.count, 1)
        XCTAssertTrue(again.putBack(first)); XCTAssertTrue(again.putBack(first)); XCTAssertEqual(again.document.meals.count, 2)
    }

    func testAnUnreadableFileIsKeptAside() throws {
        let place = try folder(), url = place.appendingPathComponent("journal.json"), journal = FoodJournal(folder: place)
        journal.add("riz", at: at(12)); journal.add("banane", at: at(13))
        try Data("{".utf8).write(to: url)
        let again = FoodJournal(folder: place)
        XCTAssertEqual(again.problem, FoodJournal.damaged); XCTAssertEqual(again.document.meals.map(\.text), ["Riz"])
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{", "reading erases nothing")
        XCTAssertTrue(again.add("kiwi", at: at(14)))
        let files = try FileManager.default.contentsOfDirectory(atPath: place.path)
        XCTAssertTrue(try files.contains { try $0 != "journal.json" && String(contentsOf: place.appendingPathComponent($0), encoding: .utf8) == "{" }, "\(files)")
    }

    func testATargetIsAWholeNumberOrNothing() {
        XCTAssertEqual(FoodTargetsSheet.read(""), .some(nil)); XCTAssertEqual(FoodTargetsSheet.read(" 2 600 "), .some(2_600))
        for wrong in ["0", "-3", "12,5", "beaucoup", "20001"] { XCTAssertNil(FoodTargetsSheet.read(wrong), wrong) }
    }

    // MARK: The page

    func testThePageIsHiddenAtFirstAndOnlyInTheNewInterface() throws {
        let page = try XCTUnwrap(ExtraPage.of(.food))
        XCTAssertFalse(page.isInMenu(modules: [], choices: [:])); XCTAssertTrue(page.isInMenu(modules: [], choices: ["goalong.page.food": true]))
        XCTAssertEqual(page.title, "Repas")
        XCTAssertEqual(GoalongNewInterface.resumed(.food, on: false), .overview); XCTAssertEqual(GoalongNewInterface.resumed(.food, on: true), .food)
        XCTAssertFalse(DashboardSection.primarySections.contains(.food)); XCTAssertEqual(DashboardSection.food.sidebarParent, .food)
    }

    func testTheApplesOutlineIsWhole() {
        let box = HomeIcons.food.boundingRect
        XCTAssertEqual(box.width, 16, accuracy: 0.5); XCTAssertEqual(box.minY, 3, accuracy: 0.1); XCTAssertEqual(box.maxY, 21, accuracy: 0.5)
    }

    func testNothingIsAskedOnline() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LocalHistoryApp/Food")
        for name in try FileManager.default.contentsOfDirectory(atPath: sources.path) where name.hasSuffix(".swift") {
            let source = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            for word in ["URLSession", "URLRequest", "https:", "NWConnection"] { XCTAssertFalse(source.contains(word), "\(name): \(word)") }
        }
    }
}
#endif
