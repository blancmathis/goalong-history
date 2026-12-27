#if os(macOS)
import Foundation

/// Energy in kcal, the rest in grams.
struct FoodValues: Equatable {
    var energy = 0.0, protein = 0.0, carbs = 0.0, fiber = 0.0

    static func + (a: Self, b: Self) -> Self { .init(energy: a.energy + b.energy, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fiber: a.fiber + b.fiber) }
    static func * (a: Self, by: Double) -> Self { .init(energy: a.energy * by, protein: a.protein * by, carbs: a.carbs * by, fiber: a.fiber * by) }
}

struct Food: Equatable {
    /// `alim_code` of the Ciqual table: where the values come from.
    let code: Int
    let name: String
    /// Grams when nobody says how much. Goalong chose it, and the page shows it.
    let portion: Double
    /// Grams of one of these: « tranche », « bol ». "1" is one piece: « 2 bananes ».
    let measures: [String: Double]
    let per100: FoodValues
    let words: [[String]]
    /// Millilitres count as grams.
    let isDrink: Bool
    /// The words after it only say which one: « pizza au thon » is one pizza. A drink or chips beside it still count.
    let takesTheRest: Bool
    /// « Omelette de 2 œufs »: the eggs are in it.
    let holdsItsEggs: Bool

    func values(grams: Double) -> FoodValues { per100 * (grams / 100) }
}

/// What the page can count, kept in the app: nothing is asked online. Values for 100 g from « Table de composition
/// nutritionnelle des aliments Ciqual 2025 », Anses, licence CC BY 4.0 (zenodo.org/records/17550133), columns « Energy,
/// Regulation EU No 1169/2011 (kcal) », « Protein », « Carbohydrate » and « Fibres ». Weights of portions are not in it.
enum FoodTable {
    static let source = "Table Ciqual 2025, Anses"
    static let all: [Food] = text.split(separator: "\n").compactMap(read)
    /// By first word, the longest name first: « beurre de cacahuète » is not butter.
    static let byWord: [String: [(words: [String], food: Food)]] = {
        var found: [String: [(words: [String], food: Food)]] = [:]
        for food in all { for words in food.words { found[words[0], default: []].append((words, food)) } }
        return found.mapValues { $0.sorted { $0.words.count > $1.words.count } }
    }()
    static let measureWords = Set(all.flatMap(\.measures.keys)).subtracting(["1"])

    /// code | name | grams of a portion | grams of a measure | kcal | protein | carbs | fibres | words | marks (l drink, p takes the rest, e holds its eggs).
    /// "t": the table says « traces » or « under what can be measured »; nothing is added.
    static func read(_ line: Substring) -> Food? {
        let cells = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard cells.count == 10, let code = Int(cells[0]), let portion = Double(cells[2]) else { return nil }
        let values = cells[4...7].compactMap { $0 == "t" ? 0 : Double($0) }
        var measures: [String: Double] = [:]
        for measure in cells[3].split(separator: " ") {
            let parts = measure.split(separator: "=")
            guard parts.count == 2, let grams = Double(parts[1]) else { return nil }
            measures[FoodWords.key(String(parts[0]))] = grams
        }
        let words = cells[8].split(separator: ",").map { FoodWords.name(String($0)) }
        guard values.count == 4, !words.isEmpty, words.allSatisfy({ !$0.isEmpty }) else { return nil }
        return Food(code: code, name: cells[1], portion: portion, measures: measures,
                    per100: FoodValues(energy: values[0], protein: values[1], carbs: values[2], fiber: values[3]), words: words,
                    isDrink: cells[9].contains("l"), takesTheRest: cells[9].contains("p"), holdsItsEggs: cells[9].contains("e"))
    }

    static let text = """
    13005|Banane|120|1=120|87.6|1.06|19.7|2.7|banane|
    13039|Pomme avec la peau|150|1=150|54|0.25|11.6|1.4|pomme|
    13397|Poire|150|1=150|49.7|0.25|11.4|3.1|poire|
    13034|Orange|150|1=150|42|0.75|8.03|2.7|orange|
    13024|Clémentine|70|1=70|45.5|0.81|9.17|1.7|clémentine,mandarine|
    13021|Kiwi|80|1=80|60.9|0.88|11|2.4|kiwi|
    13043|Pêche|130|1=130|37.9|0.91|7.55|1.5|pêche,nectarine|
    13000|Abricot|45|1=45|44.1|0.81|9.01|1.7|abricot|
    13100|Prune|50|1=50|51.6|0.7|9.92|1.4|prune|
    13395|Raisin|125|grappe=125 poignée=80|71|0.7|16.3|1.11|raisin|
    13014|Fraises|125|poignée=80 bol=200|35.1|0.63|6.03|3.8|fraise|
    13015|Framboises|125|poignée=80 bol=200|47.9|1.19|5.83|4.3|framboise|
    13028|Myrtilles|125|poignée=80 bol=200|57.7|0.87|10.6|2.4|myrtille|
    13008|Cerises|125|poignée=80 bol=200|53.7|0.81|13|1.6|cerise|
    13002|Ananas|125|tranche=80|51.6|0.25|11.7|1.2|ananas|
    13025|Mangue|150|1=250|71.1|0.63|14.3|1.6|mangue|
    13026|Melon|200|1=500 tranche=100|59.8|1.13|14.8|1.3|melon|
    13036|Pastèque|250|tranche=250|35.4|0.69|8.33|0.5|pastèque|
    13012|Figue|50|1=50|67.6|1.19|13.5|4.1|figue|
    13134|Salade de fruits|150|bol=200|79.3|0.61|18|1.36|salade de fruits|p
    13185|Compote de fruits|100|1=100 pot=100 gourde=90|80.2|0.26|19.1|1.65|compote|p
    13046|Raisins secs|30|poignée=30|322|3|73.2|4.2|raisin sec|
    13001|Abricots secs|30|1=8|239|2.88|59.1|8.3|abricot sec|
    13042|Pruneaux|30|1=8|229|1.63|55.4|5.1|pruneau|
    13011|Dattes|30|1=8|287|1.81|64.7|7.3|datte|
    32140|Flocons d’avoine, secs|50|bol=50|369|10.6|57.7|11.2|flocon d'avoine,avoine|
    9313|Porridge à l’eau|250|bol=250|69.1|2.54|10.3|1.7|porridge,porridge à l'eau|
    32004|Muesli|50|bol=50|433|8.87|63.4|6.9|muesli,granola|
    32003|Céréales du petit déjeuner|40|bol=40|402|7.96|73.2|5.99|céréales|
    7000|Pain|40|tranche=40 tartine=40 morceau=40|276|8.18|55|3.86|pain,tartine|
    7001|Baguette|60|1=250 morceau=60 tranche=15|287|8.27|58.3|2.7|baguette|
    7110|Pain complet|40|tranche=40 tartine=40|234|8.66|41.2|7.3|pain complet|
    7100|Pain de campagne|40|tranche=40 tartine=40|253|7.52|50|4.3|pain de campagne|
    7200|Pain de mie|50|tranche=25|279|7.06|50.4|2.83|pain de mie|
    7300|Biscottes|20|1=10|394|10|73.2|4.32|biscotte|
    7603|Croissant|60|1=60|417|6.56|46.2|2.41|croissant|
    7730|Pain au chocolat|70|1=70|423|7.47|45.4|3|pain au chocolat,chocolatine|
    7710|Pain au lait|40|1=40|376|8.55|49|1.5|pain au lait|
    7740|Brioche|50|tranche=50|356|7.99|52.7|2.09|brioche|
    23799|Crêpe nature|50|1=50|257|6.31|41.6|2.2|crêpe|
    23850|Gaufre|100|1=100|301|8|36.1|1.9|gaufre|
    7352|Galette de riz soufflé|18|1=9|381|8.39|77.9|3.4|galette de riz|
    7815|Tortilla de blé|45|1=45|320|8.01|53|2.89|tortilla|
    19600|Yaourt nature|125|1=125 pot=125|62.3|3.93|5.85|0.03|yaourt,yaourt nature|
    19628|Yaourt aux fruits|125|1=125 pot=125|91.2|3.29|11.7|0.43|yaourt aux fruits,yaourt à la fraise,yaourt à la vanille|
    19860|Yaourt à la grecque|150|1=150 pot=150|103|3.02|3.73|0.07|yaourt grec,yaourt à la grecque|
    19501|Fromage blanc|100|pot=100 bol=200|80|7.02|6.34|0.02|fromage blanc|
    19666|Petits-suisses|120|1=60|137|9.19|2.61|0.78|petit suisse|
    19033|Lait demi-écrémé|200|verre=200 tasse=200 bol=250|47.5|3.46|4.97|0|lait,lait demi écrémé|l
    19016|Lait entier|200|verre=200 tasse=200 bol=250|63.9|3.42|4.78|0|lait entier|l
    18113|Boisson au soja|200|verre=200 tasse=200 bol=250|46.1|3.21|2.93|0.76|lait de soja,boisson au soja|l
    18111|Boisson à l’amande|200|verre=200 tasse=200 bol=250|35.8|1.06|0.68|t|lait d'amande,boisson à l'amande|l
    18899|Boisson à l’avoine|200|verre=200 tasse=200 bol=250|41|0.25|7.78|t|lait d'avoine,boisson à l'avoine|l
    12999|Fromage|30|tranche=30 morceau=30 part=30|324|21.1|0.71|0.02|fromage|
    12110|Comté|30|tranche=30 morceau=30|413|27.8|t|0|comté|
    12115|Emmental|30|tranche=30 morceau=30 poignée=30|373|27.9|t|0|emmental|
    12114|Gruyère|30|tranche=30 morceau=30 poignée=30|408|26.3|0.78|0|gruyère|
    12001|Camembert|30|part=30 morceau=30|280|19.5|t|0|camembert|
    12814|Fromage de chèvre|30|tranche=30 morceau=30|286|19.5|0.72|0|chèvre,fromage de chèvre|
    19590|Mozzarella|125|1=125 boule=125|227|16.5|0.7|0|mozzarella|
    12066|Feta|50||284|15.1|0.45|0.2|feta|
    12120|Parmesan|10|cuillère=5|411|31.1|1.14|0|parmesan|
    12749|Fromage à raclette|100|tranche=25|342|23.4|t|0|raclette,fromage à raclette|
    16400|Beurre|10|noix=10 noisette=5 cuillère=15|753|0.64|0.71|0|beurre|
    19415|Crème fraîche 30 %|30|cuillère=15|294|2.49|1.94|t|crème fraîche|
    22010|Œuf dur|50|1=50|134|13.5|0.52|0|œuf,œuf dur|
    22014|Œuf à la coque|50|1=50|142|12.2|1.08|0|œuf à la coque|
    22505|Œuf au plat|50|1=50|157|14.6|1.4|0|œuf au plat|
    22011|Œuf poché|50|1=50|139|12.5|0.89|0|œuf poché|
    22502|Œufs brouillés|100|1=50|167|11.9|0.44|0|œuf brouillé|
    22008|Blanc d’œuf cuit|33|1=33|47.3|10.3|1.12|0|blanc d'œuf|
    22500|Omelette nature|120|1=120|196|13.8|0.9|0|omelette,omelette nature|e
    22506|Omelette au fromage|140|1=140|255|17.7|2.56|0|omelette au fromage|e
    36018|Filet de poulet cuit|130|filet=130 escalope=130|141|30.1|0|0|poulet,filet de poulet,blanc de poulet|
    36004|Cuisse de poulet cuite|130|1=130|205|25.9|t|0|cuisse de poulet|
    36306|Escalope de dinde cuite|120|escalope=120 filet=120|124|28.5|0|0|dinde|
    6200|Steak de bœuf cuit|130|1=130|128|27.6|0|0|steak,bifteck,bœuf|
    6259|Steak haché cuit|100|1=100|229|23.8|0|0|steak haché,viande hachée|
    28205|Viande de porc cuite|120|tranche=60|207|29.4|0.22|0|porc|
    28101|Côte de porc cuite|130|1=130|211|29.6|0|0|côte de porc|
    21523|Viande d’agneau cuite|120||193|28.5|0|0|agneau|
    6564|Viande de veau cuite|120||164|29.1|0.01|0|veau|
    36202|Viande de canard cuite|120||194|23.3|0|0|canard|
    28925|Jambon blanc|40|tranche=40|115|20|1.08|0|jambon,jambon blanc|
    28800|Jambon cru|20|tranche=20|239|25.9|4.27|t|jambon cru|
    30011|Saucisse de Toulouse cuite|100|1=100|279|18.8|1.28|0|saucisse|
    30005|Chipolata cuite|50|1=50|283|18.8|0.8|0|chipolata|
    30300|Saucisson sec|30|tranche=6|418|24.2|5.48|0.73|saucisson|
    8211|Pâté de campagne|40|tranche=40|323|15.5|1.5|0|pâté|
    28504|Lardons cuits|50|poignée=50|324|23.8|2|0|lardon|
    25996|Saumon cuit|130|pavé=130 filet=130 darne=150|205|23.2|0.61|0|saumon|
    26037|Saumon fumé|40|tranche=40|184|22.2|0.13|0.26|saumon fumé|
    26039|Thon au naturel|100|boîte=100|143|26.8|0|0|thon|
    25997|Cabillaud cuit|130|pavé=130 filet=130|100|23.3|t|0|cabillaud|
    26140|Poisson cuit|130|pavé=130 filet=130|142|22.5|0.32|0|poisson|
    26030|Poisson pané|100|1=50|194|11.9|13.5|0.8|poisson pané|
    26034|Sardines à l’huile|50|boîte=90|217|23.3|0.31|0|sardine|
    26019|Maquereau cuit|120|filet=60|228|21.5|t|0|maquereau|
    27006|Truite cuite|150|1=150 filet=100|183|26.6|t|0|truite|
    10007|Crevettes cuites|100|1=8|91.3|20.5|0.2|0|crevette|
    10013|Moules cuites|150||108|17.2|5.12|0|moule|
    26046|Surimi|60|1=15 bâtonnet=15|117|7.54|11.8|0.73|surimi|
    20904|Tofu|100||147|13.4|2.87|t|tofu|
    25598|Seitan|100||134|20.6|6.74|0.9|seitan|
    25590|Falafels|100|1=25|211|7.38|17.7|6|falafel|
    25621|Houmous|50|cuillère=20|258|8.06|9|5.18|houmous|
    9104|Riz blanc cuit|150|assiette=200 bol=150 cuillère=25|155|3.15|33.2|1.4|riz,riz blanc|
    9125|Riz basmati cuit|150|assiette=200 bol=150 cuillère=25|148|3.03|32.9|t|riz basmati|
    9103|Riz complet cuit|150|assiette=200 bol=150 cuillère=25|187|3.87|37.6|2.1|riz complet|
    9811|Pâtes cuites|200|assiette=200 bol=150 cuillère=25|167|6.1|31.4|2.2|pâtes,spaghetti,tagliatelle,penne,coquillette,macaroni,fusilli|
    9871|Pâtes complètes cuites|200|assiette=200 bol=150 cuillère=25|179|7.35|31.3|5.1|pâtes complètes|
    9085|Nouilles asiatiques cuisinées|300|assiette=300 bol=300|140|4.78|18.8|2.8|nouille|p
    9683|Semoule cuite|150|assiette=200 bol=150 cuillère=25|164|5.81|31|2.8|semoule|
    9341|Quinoa cuit|150|assiette=200 bol=150 cuillère=25|149|4.66|27.9|3.8|quinoa|
    9691|Boulgour cuit|150|assiette=200 bol=150 cuillère=25|131|4.31|24.1|3.7|boulgour|
    25510|Gnocchis cuits|200|assiette=200|178|5.01|34.1|1.75|gnocchi|
    4048|Pommes de terre cuites|200|1=100 assiette=200|94.9|2.05|17.2|2.15|pomme de terre,patate|
    4032|Frites|150|portion=150 barquette=150|258|3.28|32.7|3.9|frite,pommes frites|
    4047|Purée de pommes de terre|200|assiette=200 cuillère=40|96.8|2.1|13|1.64|purée,purée de pommes de terre|
    4102|Patate douce cuite|200|1=200|79.1|1.69|16.3|2.9|patate douce|
    20066|Maïs en boîte|80|cuillère=20|105|2.66|18.3|3.1|maïs|
    20360|Lentilles cuites|150|assiette=200 bol=150 cuillère=25|125|10.1|16.2|8.45|lentille|
    20503|Haricots rouges cuits|150|assiette=200 cuillère=25|116|9.63|12.3|11.6|haricot rouge|
    20502|Haricots blancs cuits|150|assiette=200 cuillère=25|112|6.75|12|13.8|haricot blanc|
    20507|Pois chiches cuits|150|assiette=200 cuillère=25|148|8.31|17.7|8.2|pois chiche|
    20326|Petits pois cuits|150|assiette=200 cuillère=25|80.7|6.38|9.93|4.8|petit pois|
    20499|Légumes cuits|150|assiette=200 cuillère=30|28.7|1.68|3.67|2.6|légume|
    20351|Brocoli cuit|150|assiette=200|30|3.17|1.79|2.59|brocoli|
    20027|Épinards cuits|150|assiette=200|19.6|3.2|0.25|2.7|épinard|
    20009|Carottes crues|100|1=100|30.2|0.78|5.16|2.9|carotte|
    26257|Carottes râpées en sauce|100|assiette=100|74.2|0.84|5.67|2.61|carotte râpée|p
    20030|Haricots verts cuits|150|assiette=200|29.4|2|3|4|haricot vert|
    20021|Courgettes cuites|150|assiette=200|15.5|0.93|1.4|1.5|courgette|
    20385|Tomate|120|1=120|19.2|0.6|3.69|1.02|tomate|
    20172|Tomates cerises|100|1=15|31.8|1.31|5.62|1.2|tomate cerise|
    20019|Concombre|100|1=300|16.8|0.65|2.87|0.5|concombre|
    20017|Chou-fleur cuit|150|assiette=200|20.9|1.6|1.6|2|chou fleur|
    20309|Choux de Bruxelles cuits|150|assiette=200|44.4|3.19|5.4|4.8|chou de bruxelles|
    20102|Champignons cuits|100|assiette=200|28.7|2.17|3|2.2|champignon|
    19999|Poivron cuit|100|1=150|33|1.11|5.42|1.99|poivron|
    20002|Aubergine cuite|150|assiette=200|27.1|0.83|4.17|2.5|aubergine|
    20003|Betterave cuite|100||41.5|1.44|7.13|2.5|betterave|
    20026|Endive|100|1=100|16.6|1.19|2.83|1.1|endive|
    20327|Poireaux cuits|150|1=150|24.7|2.56|2.23|3.4|poireau|
    20349|Asperges cuites|150|1=20|20.7|1.97|1.67|1.69|asperge|
    20045|Radis|50|1=8|11|0.94|1.53|1.4|radis|
    20034|Oignon|50|1=100|39|1.1|6.25|1.7|oignon|
    13004|Avocat|140|1=140|203|1.56|t|3.6|avocat|
    25604|Salade verte sans sauce|50|bol=50|13.5|1.01|1.5|1.3|salade,salade verte,laitue|
    20217|Roquette|50|poignée=20|27.9|2.58|2.1|1.6|roquette|
    13184|Olives|30|1=4|165|1.29|0.65|3.83|olive|
    25018|Ratatouille|200|assiette=250|57.1|1.22|4.97|2.03|ratatouille|p
    25602|Salade composée|250|bol=250 assiette=250|110|8.06|6.4|2|salade composée|p
    25628|Salade César au poulet|250|bol=250 assiette=250|151|8.13|4.88|2|salade césar|p
    25608|Taboulé|150|assiette=200|179|4.88|23.7|2.5|taboulé|p
    25516|Pizza|350|1=350 part=90 tranche=90|234|10|27.4|2.12|pizza,pizza 4 fromages,pizza quatre fromages|p
    25522|Sandwich|200|1=200|280|12.4|30.3|2.08|sandwich|p
    25647|Wrap au poulet|200|1=200|222|9.57|23.6|2.87|wrap|p
    25429|Kebab en pain|350|1=350|272|15|29.9|2|kebab|p
    25413|Hamburger|200|1=200|251|13.3|29.5|1.8|hamburger,burger|p
    25414|Cheeseburger|200|1=200|290|13.7|22.3|1.4|cheeseburger|p
    25405|Quiche lorraine|150|1=400 part=150|269|8.39|21.5|1.39|quiche|p
    25547|Croque-monsieur|130|1=130|253|10.6|26.1|1.98|croque monsieur|
    25081|Lasagnes à la viande|300|assiette=300 part=300|134|6.29|13.5|1.91|lasagne|p
    25131|Lasagnes aux légumes|300|assiette=300 part=300|120|4.38|10.1|2.25|lasagne aux légumes|
    25085|Pâtes à la bolognaise|300|assiette=300|116|5.32|13.6|1.9|pâtes à la bolognaise,spaghetti à la bolognaise,pâtes bolo|
    25135|Pâtes à la carbonara|300|assiette=300|161|5.91|14.2|1.18|pâtes à la carbonara,spaghetti à la carbonara,carbonara|
    25009|Hachis parmentier|300|assiette=300 part=300|138|5.99|9.39|1.43|hachis parmentier|
    25111|Chili con carne|300|assiette=300 bol=300|118|7.13|13|3.56|chili,chili con carne|
    25152|Couscous à la viande|400|assiette=400|128|7.59|12.5|2.53|couscous|p
    25056|Gratin dauphinois|200|assiette=250 part=200|113|3.38|14.5|1.5|gratin dauphinois|
    25137|Tartiflette|300|assiette=300 part=300|161|6|13.5|0.8|tartiflette|
    25019|Raviolis à la sauce tomate|300|assiette=300|95.3|4.22|12.5|1.41|ravioli|p
    25456|Sushis et makis|200|1=25|171|6.69|26.9|0.9|sushi,maki|p
    25674|Nems|120|1=60|216|7.45|22.4|2.8|nem|p
    25419|Rouleau de printemps|100|1=100|103|4.57|16.6|1.2|rouleau de printemps|
    25089|Cordon bleu|100|1=100|226|14|14.6|0.78|cordon bleu|
    36027|Nuggets de poulet|120|1=20|250|15.6|19.4|2.4|nugget,nugget de poulet|
    25969|Soupe|300|bol=300 assiette=300|39.5|1.42|4.81|0.94|soupe,potage,velouté|p
    15000|Amandes|30|1=1.2 poignée=30|615|18.8|9.51|12.5|amande|
    15005|Noix|30|1=5 poignée=30|709|13.3|6.88|6.7|noix|
    15004|Noisettes|30|1=1.2 poignée=30|632|14.4|7.16|11.6|noisette|
    15054|Noix de cajou|30|poignée=30|618|17.4|21.3|8.4|noix de cajou,cajou|
    15006|Noix de coco fraîche|30|morceau=30|369|3.47|4.69|10.6|noix de coco,coco|
    15009|Pistaches salées|30|poignée=30|617|18.9|15.9|9.32|pistache|
    15002|Cacahuètes salées|30|poignée=30|635|22.9|14.2|8.08|cacahuète|
    15202|Beurre de cacahuète|15|cuillère=15|643|22.2|17.3|5|beurre de cacahuète|
    15047|Graines de chia|10|cuillère=10|454|16.5|7.72|34.4|chia,graine de chia|
    31074|Chocolat noir 70 %|20|carré=10 tablette=100|591|10.4|26.9|12.8|chocolat,chocolat noir|
    31004|Chocolat au lait|20|carré=10 tablette=100|550|7.5|58.9|2.9|chocolat au lait|
    24000|Biscuits secs|25|1=8|433|7.83|67.8|3|biscuit,gâteau sec|
    24684|Cookie au chocolat|25|1=25|493|6.44|61|4.3|cookie|p
    23000|Gâteau|80|part=80 tranche=80|410|5.49|51.8|2.38|gâteau|p
    23585|Gâteau au chocolat|80|part=80 tranche=80|445|5.88|51|3.7|gâteau au chocolat|
    23951|Muffin aux fruits|80|1=80|397|4.81|49.1|1.34|muffin|p
    24630|Madeleine|25|1=25|453|5.88|52.4|1.27|madeleine|p
    23490|Tarte aux pommes|120|part=120|227|2.52|32.7|3.3|tarte aux pommes|
    23485|Tarte au citron|120|part=120|319|5.56|43.1|0.97|tarte au citron|
    23479|Tarte aux fruits|120|part=120|205|2.94|30|1.3|tarte,tarte aux fruits|p
    39500|Glace|100|boule=50 pot=100|249|2.73|32|1.06|glace,sorbet|p
    39206|Mousse au chocolat|100|1=100 pot=100|155|5.06|20.3|1.82|mousse au chocolat|
    39212|Riz au lait|125|1=125 pot=125|121|3|18.9|1.2|riz au lait|
    39230|Crème dessert|125|1=125 pot=125|138|3.5|17.4|0.77|crème dessert|p
    31000|Barre chocolatée|45|1=45|492|5.56|61.4|3.7|barre chocolatée|
    31113|Barre de céréales|25|1=25|379|5.49|74.1|3.8|barre de céréales|p
    4004|Chips|30|poignée=15 sachet=30|532|6|51|4.7|chips|p
    31060|Bonbons|30|1=5|339|4.88|76.9|1.5|bonbon|
    31008|Miel|10|cuillère=15 cac=8|331|0.65|82.1|0|miel|
    31006|Confiture|20|cuillère=20 cac=10|244|0.33|59.3|1.29|confiture|p
    31032|Pâte à tartiner|15|cuillère=20 cac=10|549|5.02|57.9|3.23|pâte à tartiner,nutella|
    31016|Sucre|5|1=5 morceau=5 cuillère=12 cac=5|399|0|99.7|0|sucre|
    17270|Huile d’olive|10|cuillère=10 cac=4|899|0.25|t|0|huile d'olive|
    11110|Vinaigrette|15|cuillère=15|475|0.55|2.91|0.75|vinaigrette|
    11054|Mayonnaise|15|cuillère=15 cac=5|692|1.33|3.41|0.26|mayonnaise,mayo|
    11008|Ketchup|15|cuillère=15 cac=5|108|1.23|23.7|1.77|ketchup|
    18004|Café sans sucre|100|1=100 tasse=100|5.78|0.25|1.35|t|café|l
    18071|Café expresso|40|1=40 tasse=40|6.54|0.25|1.16|t|expresso|l
    18151|Café au lait|200|1=200 tasse=200 bol=250|21.5|1.39|2.31|0|café au lait,café crème,cappuccino|l
    18154|Thé sans sucre|200|1=200 tasse=200 bol=250|1.26|0|0.3|0|thé,thé noir|l
    18155|Thé vert sans sucre|200|1=200 tasse=200|5.1|0|1.09|0|thé vert|l
    18022|Tisane|200|1=200 tasse=200|0.8|0|0.2|0|tisane,infusion|lp
    18066|Eau|200|verre=200 bouteille=500|0|0|0|0|eau|l
    18104|Chocolat chaud|200|1=200 tasse=200 bol=250|65.9|3.78|9.5|t|chocolat chaud|l
    2070|Jus d’orange|200|verre=200|45.4|0.61|9.61|0.28|jus d'orange|l
    2074|Jus de pomme|200|verre=200|48.9|0.17|11.4|0.23|jus de pomme|l
    2004|Jus de fruits|200|verre=200|46.8|0.53|10.2|0.28|jus,jus de fruits|lp
    2500|Smoothie|250|1=250 verre=250|60.2|0.62|12.9|1.08|smoothie|lp
    18018|Cola sucré|330|1=330 canette=330 verre=200|40.1|0|10|0|coca,cola|l
    18001|Soda sans sucres|330|1=330 canette=330 verre=200|0.23|0|0.06|t|coca zero,cola zero,soda zero|l
    5001|Bière|250|1=250 canette=330 bouteille=330 verre=250 pinte=500|39|0.39|3.12|0|bière|l
    5210|Vin|120|verre=120|76.7|0.16|0.96|t|vin,vin blanc,vin rosé|l
    5214|Vin rouge|120|verre=120|75.7|0.16|0|t|vin rouge|l
    """
}
#endif
