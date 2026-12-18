import Foundation

struct HindiKeyedTask {
    let turn: Int
    let piece: Int
    let task: SuggestedTask
}

struct HindiDecision {
    var text: String
    var evidence: [SourceEvidence]
    var proposed: Bool
    var detail: String?
    var turnIndex: Int
}

struct HindiOpenIssue {
    var subject: String
    var pending: Bool
    var nextMeeting: Bool
    var undecided: Bool
    var evidence: [SourceEvidence]
    var turnIndex: Int

    var text: String {
        let suffix = nextMeeting ? " (next meeting)" : ""
        if undecided { return subject + " not yet decided" + suffix }
        if pending { return subject + " is still pending" + suffix }
        return subject + " to be discussed in the next meeting"
    }
}

struct HindiTopic {
    var title: String
    var evidence: SourceEvidence
}

struct HindiOpinion {
    var subject: String
    var reason: String?
    var evidence: SourceEvidence
}

/// Everything the Hindi/Hinglish grammar found in a transcript.
struct HindiAnalysis {
    var tasks: [HindiKeyedTask] = []
    var decisions: [HindiDecision] = []
    var openIssues: [HindiOpenIssue] = []
    var topics: [HindiTopic] = []
    var statementTopics: [String] = []
    var opinions: [HindiOpinion] = []
    var claimedKeys: Set<String> = []
    var hasDevanagari = false

    var isActive: Bool {
        !(tasks.isEmpty && decisions.isEmpty && openIssues.isEmpty && topics.isEmpty)
    }

    var agendaTopics: [String] { topics.map { $0.title } }

    /// True when the Hindi grammar already handled this sentence, so the older
    /// rules must not produce a second, lower quality item from it.
    func isClaimed(_ sentence: String) -> Bool {
        if claimedKeys.isEmpty { return false }
        for part in sentence.components(separatedBy: "\u{0964}") {
            let key = HindiText.claimKey(part)
            if !key.isEmpty, claimedKeys.contains(key) { return true }
        }
        return false
    }
}

enum HindiMeetingExtractor {
    static func analyze(_ turns: [AnalysisTurn], context: ExtractionContext) -> HindiAnalysis {
        let runner = Runner(turns: turns, context: context)
        return runner.run()
    }

    /// True when a "chalo ... karte hain" sentence names a date or stresses the choice, so it is a decision
    /// and not just "let's start the meeting".
    static func settlesChoice(_ sentence: String) -> Bool {
        let keys = HindiText.tokenize(sentence).map { $0.key }
        if keys.contains("hi") || keys.contains("final") { return true }
        for index in 0..<keys.count where index + 1 < keys.count {
            if Int(keys[index]) != nil, HindiText.months.contains(keys[index + 1]) { return true }
        }
        return false
    }

    // MARK: - Vocabulary

    static let leadFillers: Set<String> = [
        "haan", "ji", "hello", "hi", "namaste", "accha", "ok", "okay", "aur", "to", "toh", "arre", "are", "so",
        "well", "and", "also", "then", "zaroor", "bilkul", "sure", "yes", "yeah", "right", "great", "perfect",
        "achha", "dekho", "suno", "waise", "matlab", "phir", "fir", "actually", "basically", "lekin", "thik"
    ]
    static let tailFillers: Set<String> = [
        "hai", "hain", "ho", "hoga", "hogi", "honge", "na", "ji", "please", "plz", "pls", "to", "toh", "zara", "yaar", "bhai"
    ]
    static let pronouns: Set<String> = [
        "main", "mai", "mujhe", "mujhse", "hum", "hamein", "tum", "tumhe", "tumse", "aap", "aapko", "tu", "wo", "ye", "yah",
        "yahi", "us", "is", "uska", "iska", "mere", "hamara", "i", "you", "we"
    ]
    static let objectNoise: Set<String> = [
        "tak", "ko", "ka", "ki", "ke", "se", "par", "pe", "mein", "bhi", "hi", "ek", "ab", "abhi", "kya", "na",
        "please", "plz", "zara", "jaldi", "to", "aur", "ya", "phir", "bas", "kuch", "sab", "jaake", "acche", "baare", "dhyan"
    ]
    static let phraseNoise: Set<String> = [
        "ko", "ka", "ki", "ke", "se", "par", "pe", "mein", "bhi", "hi", "ek", "ab", "abhi", "kya", "na", "to", "ya",
        "yah", "yahi", "ye", "wo", "wahi", "is", "us", "hamein", "hum", "main", "tum", "aap", "mujhe", "lagta", "hai",
        "hain", "ho", "hoga", "mere", "hisaab", "khayal", "ki", "isko", "usko", "aur", "chalo", "thik", "haan",
        "karna", "karni", "karne", "kar", "karte", "karenge", "lete", "rakhte", "chahiye", "sahi", "rahega", "accha"
    ]
    static let documentWords: Set<String> = [
        "agenda", "report", "presentation", "plan", "deck", "document", "notes", "summary", "proposal", "budget",
        "schedule", "timeline", "slides", "sheet", "minutes", "draft", "email", "mail", "invoice", "quote",
        "contract", "list"
    ]
    static let determiners: Set<String> = ["the", "a", "an", "this", "that", "our", "my", "your", "his", "her", "their", "some", "all"]
    static let englishVerbs: Set<String> = [
        "send", "share", "prepare", "create", "update", "review", "approve", "confirm", "schedule", "contact", "check",
        "provide", "complete", "submit", "draft", "call", "email", "deliver", "finalize", "finalise", "investigate",
        "resolve", "book", "organize", "organise", "arrange", "fix", "ping", "remind", "coordinate", "publish",
        "forward", "upload", "notify", "inform", "discuss", "cancel", "reschedule", "follow", "test"
    ]
    static let subjectNoise: Set<String> = ["abhi", "ab", "bhi", "to", "hi", "ka", "ki", "ke", "ko", "par", "pe", "mein", "se",
                "ye", "yah", "wo", "uska", "uski", "us", "is", "isko", "usko", "hai", "hain", "ho", "hua", "hui", "hue",
                "ya", "nahi", "karna", "karne", "karni", "chahiye", "kya", "agli", "agle", "meeting", "baat", "karenge",
                "hamara", "tha", "gaya", "pata", "wala", "sab", "kuch"]
    static let launchVerbs: Set<String> = ["launch", "release", "ship", "start", "deploy", "publish", "begin"]

    static let nounVerbs: [String: String] = [
        "taiyaar": "Prepare", "baat": "Discuss", "shuru": "Start", "khatam": "Finish", "poora": "Complete", "final": "Finalize"
    ]
    static let baseLemma: [String: String] = [
        "kar": "Handle", "bhej": "Send", "bana": "Create", "de": "Provide", "dekh": "Review"
    ]
    static let stemKeys: Set<String> = ["kar", "bhej", "bana", "de", "dekh"]

    /// Verb stems whose second-person future ("समझोगी", "likhoge") hands the listener a piece of work.
    /// Only stems listed here count, so "तुम जाओगी" (you will go) stays plain talk.
    static let futureRequestStems: [String: String] = {
        var table: [String: String] = [:]
        let entries: [(String, [String])] = [
            ("Understand", ["समझ", "samajh", "samjh"]),
            ("Explain", ["बता", "samjha", "समझा", "bata"]),
            ("Find", ["ढूंढ", "ढूढ", "dhoondh", "dhundh", "dhoond", "dhund"]),
            ("Research", ["खोज", "khoj"]),
            ("Write", ["लिख", "likh"]),
            ("Read", ["पढ", "padh"]),
            ("Learn", ["सीख", "seekh", "sikh"]),
            ("Think through", ["सोच", "soch"]),
            ("Fix", ["सुधार", "sudhar"]),
            ("Check", ["चेक", "check"]),
            ("Test", ["टेस्ट", "test"])
        ]
        for (lemma, stems) in entries {
            for stem in stems { table[HindiText.normalized(stem)] = lemma }
        }
        return table
    }()

    /// The English verb for a second-person future request ("बताओगी" -> "Explain"), or nil.
    static func futureRequestLemma(_ token: HindiToken) -> String? {
        let word = token.isDevanagari ? HindiText.normalized(token.raw) : token.key
        let suffixes = token.isDevanagari
            ? ["\u{094B}\u{0917}\u{0947}", "\u{094B}\u{0917}\u{0940}", "\u{0913}\u{0917}\u{0947}", "\u{0913}\u{0917}\u{0940}"]
            : ["oge", "ogi"]
        // Compared by scalar: "ोगी" opens with a vowel sign, which Character-based hasSuffix never matches.
        let scalars = Array(word.unicodeScalars)
        for suffix in suffixes {
            let tail = Array(suffix.unicodeScalars)
            guard scalars.count > tail.count, Array(scalars.suffix(tail.count)) == tail else { continue }
            var stem = ""
            stem.unicodeScalars.append(contentsOf: scalars.dropLast(tail.count))
            if let lemma = futureRequestStems[stem] { return lemma }
        }
        return nil
    }

    enum Person { case first, second, third }

    struct Inflection {
        let person: Person
        let aux: Bool
        let stem: String?
        let modal: Bool
        let obligation: Bool
    }

    static let inflections: [String: Inflection] = {
        var table: [String: Inflection] = [:]
        func add(_ keys: [String], _ person: Person, aux: Bool, stem: String?, modal: Bool = false, obligation: Bool = false) {
            for key in keys {
                table[key] = Inflection(person: person, aux: aux, stem: stem, modal: modal, obligation: obligation)
            }
        }
        add(["dena", "do", "dijiye", "lo", "lena"], .second, aux: true, stem: nil)
        add(["doge", "dogi", "loge", "logi"], .second, aux: true, stem: nil)
        add(["sakte", "sakti", "sakta"], .second, aux: true, stem: nil, modal: true)
        add(["dunga", "dungi", "lunga", "lungi"], .first, aux: true, stem: nil)
        add(["dega", "degi", "denge", "lega", "legi", "lenge"], .third, aux: true, stem: nil)
        add(["karo", "kijiye", "kariye", "karen", "karoge", "karogi"], .second, aux: false, stem: "kar")
        add(["karna", "karni", "karne"], .second, aux: false, stem: "kar", obligation: true)
        add(["karega", "karegi", "karenge"], .third, aux: false, stem: "kar")
        add(["karunga", "karungi"], .first, aux: false, stem: "kar")
        add(["bhejo", "bhejiye", "bhejoge", "bhejogi"], .second, aux: false, stem: "bhej")
        add(["bhejna"], .second, aux: false, stem: "bhej", obligation: true)
        add(["bhejega", "bhejegi", "bhejenge"], .third, aux: false, stem: "bhej")
        add(["bhejunga", "bhejungi"], .first, aux: false, stem: "bhej")
        add(["banao", "banaiye", "banaoge", "banaogi"], .second, aux: false, stem: "bana")
        add(["banana"], .second, aux: false, stem: "bana", obligation: true)
        add(["banayega", "banayegi", "banayenge"], .third, aux: false, stem: "bana")
        add(["banaunga", "banaungi"], .first, aux: false, stem: "bana")
        add(["dekhna"], .second, aux: false, stem: "dekh", obligation: true)
        add(["dekhega", "dekhegi", "dekhenge"], .third, aux: false, stem: "dekh")
        add(["dekhunga", "dekhungi"], .first, aux: false, stem: "dekh")
        return table
    }()
}

