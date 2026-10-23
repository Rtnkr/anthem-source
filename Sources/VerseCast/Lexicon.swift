import Foundation

/// Original-language word study: key English words → Greek/Hebrew roots with Strong's numbers.
struct LexiconEntry: Identifiable, Hashable {
    enum Language: String { case greek = "Greek", hebrew = "Hebrew" }
    var id: String { strongs }
    let english: [String]           // English words (any form) that point at this entry
    let language: Language
    let original: String
    let translit: String
    let strongs: String
    let meaning: String
}

enum Lexicon {
    static let entries: [LexiconEntry] = [
        // Greek
        .init(english: ["love", "loved", "loves", "loving"], language: .greek, original: "ἀγάπη", translit: "agapē", strongs: "G26", meaning: "Self-giving, unconditional love that chooses the good of the other."),
        .init(english: ["love", "loved", "loves", "friend", "friends", "brotherly"], language: .greek, original: "φιλέω", translit: "phileō", strongs: "G5368", meaning: "Affection and warm friendship; to be fond of."),
        .init(english: ["grace", "gracious"], language: .greek, original: "χάρις", translit: "charis", strongs: "G5485", meaning: "Favor and kindness given freely, without being earned."),
        .init(english: ["faith"], language: .greek, original: "πίστις", translit: "pistis", strongs: "G4102", meaning: "Trust, firm conviction and faithfulness."),
        .init(english: ["believe", "believes", "believed", "believing", "believer", "believers"], language: .greek, original: "πιστεύω", translit: "pisteuō", strongs: "G4100", meaning: "To trust, to place confidence in, to entrust oneself to."),
        .init(english: ["peace"], language: .greek, original: "εἰρήνη", translit: "eirēnē", strongs: "G1515", meaning: "Wholeness and harmony; rest in right relationship with God."),
        .init(english: ["hope"], language: .greek, original: "ἐλπίς", translit: "elpis", strongs: "G1680", meaning: "Confident expectation of good — not wishful thinking."),
        .init(english: ["word"], language: .greek, original: "λόγος", translit: "logos", strongs: "G3056", meaning: "Word, message, reason; in John 1, the self-expression of God."),
        .init(english: ["church", "churches"], language: .greek, original: "ἐκκλησία", translit: "ekklēsia", strongs: "G1577", meaning: "An assembly of those called out and gathered together."),
        .init(english: ["repent", "repentance", "repented"], language: .greek, original: "μετάνοια", translit: "metanoia", strongs: "G3341", meaning: "A change of mind that leads to a changed direction of life."),
        .init(english: ["save", "saved", "saves", "salvation", "savior", "saviour"], language: .greek, original: "σωτηρία", translit: "sōtēria", strongs: "G4991", meaning: "Rescue, deliverance and being made whole."),
        .init(english: ["glory", "glorify", "glorified"], language: .greek, original: "δόξα", translit: "doxa", strongs: "G1391", meaning: "Splendor, radiance and honor; the visible weight of God's presence."),
        .init(english: ["holy", "saint", "saints"], language: .greek, original: "ἅγιος", translit: "hagios", strongs: "G40", meaning: "Set apart for God; sacred and pure."),
        .init(english: ["sanctify", "sanctified", "sanctification"], language: .greek, original: "ἁγιάζω", translit: "hagiazō", strongs: "G37", meaning: "To make holy, to set apart for God's purposes."),
        .init(english: ["spirit"], language: .greek, original: "πνεῦμα", translit: "pneuma", strongs: "G4151", meaning: "Breath, wind and spirit; used of the Holy Spirit."),
        .init(english: ["gospel"], language: .greek, original: "εὐαγγέλιον", translit: "euangelion", strongs: "G2098", meaning: "Good news — originally a herald's announcement of victory."),
        .init(english: ["righteous", "righteousness"], language: .greek, original: "δικαιοσύνη", translit: "dikaiosynē", strongs: "G1343", meaning: "Being in right standing with God; justice and uprightness."),
        .init(english: ["justify", "justified", "justification"], language: .greek, original: "δικαιόω", translit: "dikaioō", strongs: "G1344", meaning: "To declare righteous; to acquit."),
        .init(english: ["sin", "sins", "sinned", "sinners", "sinner"], language: .greek, original: "ἁμαρτία", translit: "hamartia", strongs: "G266", meaning: "Missing the mark; falling short of God's standard."),
        .init(english: ["forgive", "forgave", "forgiven", "forgiveness"], language: .greek, original: "ἀφίημι", translit: "aphiēmi", strongs: "G863", meaning: "To release, send away and cancel a debt."),
        .init(english: ["mercy", "merciful"], language: .greek, original: "ἔλεος", translit: "eleos", strongs: "G1656", meaning: "Compassion shown to those in need."),
        .init(english: ["servant", "servants", "slave", "bondservant"], language: .greek, original: "δοῦλος", translit: "doulos", strongs: "G1401", meaning: "A bondservant — someone belonging wholly to a master."),
        .init(english: ["fellowship"], language: .greek, original: "κοινωνία", translit: "koinōnia", strongs: "G2842", meaning: "Partnership and sharing life in common."),
        .init(english: ["worship"], language: .greek, original: "προσκυνέω", translit: "proskuneō", strongs: "G4352", meaning: "To bow down in reverence and homage."),
        .init(english: ["disciple", "disciples"], language: .greek, original: "μαθητής", translit: "mathētēs", strongs: "G3101", meaning: "A learner and follower who apprentices under a master."),
        .init(english: ["apostle", "apostles"], language: .greek, original: "ἀπόστολος", translit: "apostolos", strongs: "G652", meaning: "One who is sent out with authority."),
        .init(english: ["covenant", "testament"], language: .greek, original: "διαθήκη", translit: "diathēkē", strongs: "G1242", meaning: "A binding agreement or will established by God."),
        .init(english: ["life", "live", "lives", "eternal"], language: .greek, original: "ζωή", translit: "zōē", strongs: "G2222", meaning: "Life in its fullness — the life that comes from God."),
        .init(english: ["truth"], language: .greek, original: "ἀλήθεια", translit: "alētheia", strongs: "G225", meaning: "Reality; what is genuine and unconcealed."),
        .init(english: ["light"], language: .greek, original: "φῶς", translit: "phōs", strongs: "G5457", meaning: "Light; revelation and purity."),
        .init(english: ["world"], language: .greek, original: "κόσμος", translit: "kosmos", strongs: "G2889", meaning: "The ordered world, and the people who live in it."),
        .init(english: ["redeem", "redeemed", "redemption", "ransom"], language: .greek, original: "ἀπολύτρωσις", translit: "apolytrōsis", strongs: "G629", meaning: "Release by payment of a ransom."),
        .init(english: ["reconcile", "reconciled", "reconciliation"], language: .greek, original: "καταλλάσσω", translit: "katallassō", strongs: "G2644", meaning: "To restore a broken relationship to harmony."),
        .init(english: ["christ"], language: .greek, original: "Χριστός", translit: "Christos", strongs: "G5547", meaning: "The Anointed One — the Greek form of 'Messiah'."),
        .init(english: ["lord"], language: .greek, original: "κύριος", translit: "kyrios", strongs: "G2962", meaning: "Master and sovereign owner; used for Jesus and for God."),
        .init(english: ["joy", "rejoice", "rejoicing"], language: .greek, original: "χαρά", translit: "chara", strongs: "G5479", meaning: "Deep gladness that doesn't depend on circumstances."),
        .init(english: ["prayer", "pray", "praying"], language: .greek, original: "προσευχή", translit: "proseuchē", strongs: "G4335", meaning: "Speaking to God; a place and act of prayer."),
        .init(english: ["blessed", "blessing"], language: .greek, original: "μακάριος", translit: "makarios", strongs: "G3107", meaning: "Happy, favored — fortunate in God's sight."),
        .init(english: ["kingdom"], language: .greek, original: "βασιλεία", translit: "basileia", strongs: "G932", meaning: "Royal rule — the reign of a king, not only a territory."),
        .init(english: ["baptize", "baptized", "baptism"], language: .greek, original: "βαπτίζω", translit: "baptizō", strongs: "G907", meaning: "To immerse or dip."),
        .init(english: ["resurrection"], language: .greek, original: "ἀνάστασις", translit: "anastasis", strongs: "G386", meaning: "A standing up again; rising from the dead."),
        .init(english: ["wisdom"], language: .greek, original: "σοφία", translit: "sophia", strongs: "G4678", meaning: "Skill in living well; insight from God."),
        .init(english: ["mystery"], language: .greek, original: "μυστήριον", translit: "mystērion", strongs: "G3466", meaning: "A divine secret now revealed."),
        // Hebrew
        .init(english: ["mercy", "lovingkindness", "kindness", "steadfast", "love"], language: .hebrew, original: "חֶסֶד", translit: "ḥesed", strongs: "H2617", meaning: "Steadfast covenant love and loyalty."),
        .init(english: ["peace"], language: .hebrew, original: "שָׁלוֹם", translit: "shalom", strongs: "H7965", meaning: "Completeness, wholeness, welfare and rest."),
        .init(english: ["god"], language: .hebrew, original: "אֱלֹהִים", translit: "Elohim", strongs: "H430", meaning: "God — the Creator, mighty and supreme."),
        .init(english: ["lord"], language: .hebrew, original: "יְהוָה", translit: "YHWH", strongs: "H3068", meaning: "The personal, covenant name of God — 'I AM'."),
        .init(english: ["created", "create", "creation"], language: .hebrew, original: "בָּרָא", translit: "bārā'", strongs: "H1254", meaning: "To create — used only with God as the subject."),
        .init(english: ["spirit", "breath", "wind"], language: .hebrew, original: "רוּחַ", translit: "ruach", strongs: "H7307", meaning: "Breath, wind and spirit."),
        .init(english: ["heart"], language: .hebrew, original: "לֵב", translit: "lev", strongs: "H3820", meaning: "The inner person: mind, will and emotions."),
        .init(english: ["soul", "life"], language: .hebrew, original: "נֶפֶשׁ", translit: "nephesh", strongs: "H5315", meaning: "A living being; life, self and appetite."),
        .init(english: ["righteous", "righteousness"], language: .hebrew, original: "צְדָקָה", translit: "tsedaqah", strongs: "H6666", meaning: "Righteousness and justice; right living."),
        .init(english: ["salvation", "save", "saved"], language: .hebrew, original: "יְשׁוּעָה", translit: "yeshuʿah", strongs: "H3444", meaning: "Deliverance and victory."),
        .init(english: ["holy"], language: .hebrew, original: "קָדוֹשׁ", translit: "qadosh", strongs: "H6918", meaning: "Set apart; sacred; wholly other."),
        .init(english: ["praise"], language: .hebrew, original: "הָלַל", translit: "halal", strongs: "H1984", meaning: "To praise, boast in and celebrate (root of 'hallelujah')."),
        .init(english: ["fear", "reverence"], language: .hebrew, original: "יִרְאָה", translit: "yirah", strongs: "H3374", meaning: "Awe and reverence; fear."),
        .init(english: ["wisdom"], language: .hebrew, original: "חָכְמָה", translit: "chokmah", strongs: "H2451", meaning: "Skill and wisdom for living."),
        .init(english: ["sabbath", "rest"], language: .hebrew, original: "שַׁבָּת", translit: "shabbat", strongs: "H7676", meaning: "Ceasing from work; sacred rest."),
        .init(english: ["messiah", "anointed"], language: .hebrew, original: "מָשִׁיחַ", translit: "mashiach", strongs: "H4899", meaning: "The Anointed One."),
        .init(english: ["redeem", "redeemed", "redeemer"], language: .hebrew, original: "גָּאַל", translit: "gāʾal", strongs: "H1350", meaning: "To redeem, acting as a kinsman-redeemer."),
        .init(english: ["glory"], language: .hebrew, original: "כָּבוֹד", translit: "kavod", strongs: "H3519", meaning: "Weight, honor and glory."),
        .init(english: ["wait", "hope"], language: .hebrew, original: "קָוָה", translit: "qavah", strongs: "H6960", meaning: "To wait with expectation, twisting hope like a cord."),
        .init(english: ["blessed"], language: .hebrew, original: "אַשְׁרֵי", translit: "ashrey", strongs: "H835", meaning: "Happy, blessed — flourishing."),
        .init(english: ["covenant"], language: .hebrew, original: "בְּרִית", translit: "berit", strongs: "H1285", meaning: "A covenant: a binding bond between God and his people."),
        .init(english: ["sin", "transgression", "iniquity"], language: .hebrew, original: "חַטָּאת", translit: "chattat", strongs: "H2403", meaning: "Sin; missing the mark."),
    ]

    /// Everyday words too common in sermons to flag on their own.
    static let generic: Set<String> = ["life", "world", "word", "light", "god", "lord", "spirit", "heart", "rest", "live", "pray", "wait", "friend"]

    /// Words worth flagging when they come up in a sermon (as opposed to merely appearing in a verse).
    static let notable: Set<String> = [
        "grace", "faith", "repent", "repentance", "redeem", "redeemed", "redemption", "ransom", "righteous", "righteousness",
        "justify", "justified", "justification", "sanctify", "sanctified", "sanctification", "covenant", "gospel", "mercy", "forgive",
        "forgiven", "forgiveness", "salvation", "glory", "peace", "hope", "reconcile", "reconciled", "reconciliation", "resurrection",
        "baptize", "baptized", "baptism", "disciple", "disciples", "apostle", "fellowship", "worship", "mystery", "wisdom", "kingdom",
        "blessed", "propitiation", "atonement", "holy", "sabbath", "messiah", "christ", "hesed", "lovingkindness", "agape",
    ]

    private static let index: [String: [LexiconEntry]] = {
        var m: [String: [LexiconEntry]] = [:]
        for e in entries { for w in e.english { m[w, default: []].append(e) } }
        return m
    }()

    /// Entries for words in `text`. When `book` is known, prefers Hebrew for the Old Testament and Greek for the New.
    static func entries(in text: String, book: Int? = nil, limit: Int = 12) -> [LexiconEntry] {
        var seen = Set<String>(), out: [LexiconEntry] = []
        let words = text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        for w in words {
            for e in index[w] ?? [] {
                if let book, (book <= 39) != (e.language == .hebrew) { continue }
                if seen.insert(e.strongs).inserted { out.append(e) }
            }
        }
        return Array(out.prefix(limit))
    }
}
