import Foundation

/// Bereiche im Laden, in der Reihenfolge eines typischen Supermarkts.
enum Category: Int, CaseIterable, Comparable, Identifiable {
    case obstGemuese
    case brot
    case kuehlregal
    case fleisch
    case trocken
    case suess
    case getraenke
    case tiefkuehl
    case drogerie
    case sonstiges

    var id: Int { rawValue }

    static func < (lhs: Category, rhs: Category) -> Bool { lhs.rawValue < rhs.rawValue }

    var name: String {
        switch self {
        case .obstGemuese: return "Obst & Gemüse"
        case .brot: return "Brot & Backwaren"
        case .kuehlregal: return "Kühlregal"
        case .fleisch: return "Fleisch & Wurst"
        case .trocken: return "Trockenware & Konserven"
        case .suess: return "Süßes & Snacks"
        case .getraenke: return "Getränke"
        case .tiefkuehl: return "Tiefkühl"
        case .drogerie: return "Drogerie & Haushalt"
        case .sonstiges: return "Sonstiges"
        }
    }

    var symbol: String {
        switch self {
        case .obstGemuese: return "carrot"
        case .brot: return "birthday.cake"
        case .kuehlregal: return "refrigerator"
        case .fleisch: return "fork.knife"
        case .trocken: return "takeoutbag.and.cup.and.straw"
        case .suess: return "popcorn"
        case .getraenke: return "waterbottle"
        case .tiefkuehl: return "snowflake"
        case .drogerie: return "sparkles"
        case .sonstiges: return "basket"
        }
    }

    /// Stichwörter je Bereich. Ein Stichwort mit "=" davor muss ein ganzes Wort sein,
    /// alle anderen dürfen auch in zusammengesetzten Wörtern stecken ("Weizenmehl").
    /// Die Prüfreihenfolge ist wichtig: "Brokkoli tiefgefroren" soll Tiefkühl werden.
    private static let rules: [(Category, [String])] = [
        (.tiefkuehl, ["tiefgefroren", "tiefkühl", "=tk", "gefroren", "kroketten", "pommes",
                      "fischstäbchen", "=eis", "speiseeis", "rahmspinat", "tiefkuehl"]),
        (.drogerie, ["zahnpasta", "zahnbürste", "shampoo", "duschgel", "seife", "deo",
                     "toilettenpapier", "klopapier", "küchenrolle", "taschentücher", "spülmittel",
                     "waschmittel", "weichspüler", "müllbeutel", "schwamm", "handcreme", "rasier",
                     "batterie", "alufolie", "frischhaltefolie", "backpapier", "windel", "tabs"]),
        (.getraenke, ["wasser", "saft", "schorle", "limo", "cola", "bier", "=wein", "rotwein", "weißwein", "sekt",
                      "kaffee", "=tee", "teebeutel", "kakao", "sprudel", "radler"]),
        (.suess, ["schoko", "keks", "chips", "gummibär", "bonbon", "praline", "lebkuchen",
                  "stollen", "kuchen", "waffel", "riegel", "nüsse", "erdnüss", "salzstangen",
                  "flips", "cracker", "marzipan", "dominosteine", "spekulatius"]),
        (.fleisch, ["fleisch", "hack", "wurst", "schinken", "salami", "speck", "hähnchen",
                    "huhn", "pute", "rind", "schwein", "steak", "schnitzel", "bratwurst",
                    "würstchen", "lachs", "fisch", "garnelen", "aufschnitt", "leberwurst",
                    "kassler", "gulasch", "braten", "filet", "lende", "rouladen", "=ente", "=gans"]),
        (.kuehlregal, ["milch", "käse", "kaese", "joghurt", "quark", "butter", "sahne",
                       "schmand", "=eier", "=ei", "frischkäse", "mozzarella", "feta", "parmesan",
                       "raclette", "gouda", "camembert", "margarine", "pudding", "skyr",
                       "creme fraiche", "crème fraîche", "hefe", "tofu", "blätterteig", "pizzateig",
                       "aufstrich", "hummus"]),
        (.brot, ["brot", "brötchen", "semmel", "toast", "baguette", "croissant", "laugen",
                 "knäcke", "zwieback", "ciabatta", "wrap", "tortilla"]),
        (.trocken, ["mehl", "zucker", "nudeln", "spaghetti", "pasta", "=reis", "linsen",
                    "müsli", "haferflocken", "cornflakes", "öl", "essig", "salz", "pfeffer",
                    "gewürz", "brühe", "dose", "konserve", "passiert", "tomatenmark", "ketchup",
                    "senf", "mayo", "honig", "marmelade", "konfitüre", "nutella", "backpulver",
                    "vanille", "stärke", "grieß", "soße", "sauce", "pesto", "bohnen", "mais",
                    "kichererbsen", "couscous", "bulgur", "quinoa", "zimt", "kakaopulver"]),
        (.obstGemuese, ["apfel", "äpfel", "birne", "banane", "mandarine", "orange", "zitrone",
                        "limette", "traube", "beere", "kiwi", "ananas", "mango", "melone",
                        "pfirsich", "pflaume", "kirsch", "avocado", "kartoffel", "zwiebel",
                        "knoblauch", "möhre", "karotte", "gurke", "tomate", "paprika", "salat",
                        "brokkoli", "broccoli", "blumenkohl", "romanesco", "fraktal", "kohl",
                        "zucchini", "aubergine", "pilz", "champignon", "lauch", "porree",
                        "sellerie", "spinat", "kürbis", "radieschen", "rucola", "ingwer",
                        "petersilie", "schnittlauch", "basilikum", "kräuter", "fenchel",
                        "spargel", "rote bete", "süßkartoffel", "pastinake", "erbsen"]),
    ]

    static func of(_ title: String) -> Category {
        let lower = title.lowercased()
        let words = Set(lower.split(whereSeparator: { !$0.isLetter }).map(String.init))
        for (category, keywords) in rules {
            for keyword in keywords {
                if keyword.hasPrefix("=") {
                    if words.contains(String(keyword.dropFirst())) { return category }
                } else if lower.contains(keyword) {
                    return category
                }
            }
        }
        return .sonstiges
    }
}
