import Foundation

/// Word lists used by more than one part of the engine.
///
/// Lists that only one function needs stay next to that function as `private static let`.
/// The engine's stopword and pronoun lists differ on purpose (a name filter must drop
/// "deck" and "Friday", a question tokenizer must keep "deadline"), so they are not merged.
/// `VidurTokenizer.stopWords` remains the shared list for the Vidur question tokenizer.
enum WordLists {
    /// Words that are never a person's name: pronouns, fillers, weekdays, months and common
    /// meeting nouns. Used by task-owner extraction and by minutes name detection.
    static let nameStopwords: Set<String> = Set<String>([
        "i", "i'll", "i'm", "i've", "we'll", "we're", "you'll", "it's", "that's", "there's", "we", "you", "he", "she", "it", "they", "me", "us", "them", "this", "that", "these", "those", "there",
        "here", "the", "a", "an", "and", "or", "but", "so", "also", "then", "now", "well", "okay", "ok", "yes", "no",
        "yeah", "yep", "nope", "sure", "thanks", "thank", "hello", "hi", "hey", "please", "sorry", "right", "great",
        "cool", "fine", "good", "perfect", "alright", "actually", "basically", "finally", "next", "first", "last",
        "can", "could", "would", "will", "should", "shall", "may", "might", "must", "do", "does", "did", "is", "are",
        "was", "were", "has", "have", "had", "be", "let", "lets", "let's", "if", "when", "what", "who", "why", "how",
        "where", "which", "while", "after", "before", "once", "since", "because", "maybe", "perhaps", "someone",
        "anyone", "everyone", "everybody", "somebody", "nobody", "all", "both", "each", "team", "speaker", "speakers",
        "guys", "folks", "sir", "madam", "mam", "ma'am", "boss", "bro", "brother", "dude",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "tonight",
        "yesterday", "january", "february", "march", "april", "june", "july", "august", "september", "october",
        "november", "december",
        "agenda", "estimate", "estimates", "deck", "budget", "report", "reports", "notes", "note", "minutes",
        "meeting", "meetings", "call", "calls", "email", "emails", "mail", "invoice", "invoices", "contract",
        "contracts", "proposal", "proposals", "document", "documents", "doc", "docs", "file", "files", "sheet",
        "spreadsheet", "slides", "slide", "presentation", "demo", "design", "designs", "plan", "plans", "task",
        "tasks", "ticket", "tickets", "issue", "issues", "bug", "bugs", "feature", "features", "release", "launch",
        "vendor", "vendors", "client", "clients", "customer", "customers", "room", "venue", "schedule", "timeline",
        "quote", "quotes", "payment", "payments", "order", "orders", "update", "updates", "review", "draft", "list",
        "summary", "details", "data", "numbers", "figures", "pricing", "price", "cost", "costs", "sales", "marketing",
        "finance", "legal", "hr", "it", "product", "project", "projects", "sprint", "roadmap", "stage", "phase",
        "approval", "access", "code", "build", "tests", "test", "feedback", "follow", "followup", "reminder",
        "haan", "haanji", "han", "nahi", "nahin", "accha", "achha", "theek", "thik", "kal", "aaj", "parso", "abhi",
        "phir", "fir", "toh", "to", "kya", "kaun", "kab", "kyun", "sab", "koi", "hum", "ham", "main", "mai", "mein",
        "tum", "tu", "aap", "woh", "wo", "vo", "yeh", "ye", "ji", "bhai", "chalo", "bas", "bilkul", "done", "wait",
        "hamara", "humara", "log", "bhi", "aur", "lekin", "par", "magar", "agar", "jab", "tab", "ab",
        "tay", "final", "decide", "hua", "hui", "gaya", "hai", "pehle", "baad", "ek", "sirf", "dekho", "suno", "arre", "matlab", "jaise", "kuch",
        "\u{0939}\u{093E}\u{0901}", "\u{0939}\u{093E}\u{0902}", "\u{091C}\u{0940}", "\u{0920}\u{0940}\u{0915}",
        "\u{0905}\u{091A}\u{094D}\u{091B}\u{093E}", "\u{0938}\u{0941}\u{0928}\u{094B}", "\u{092F}\u{0939}",
        "\u{0935}\u{0939}", "\u{0939}\u{092E}", "\u{092E}\u{0948}\u{0902}", "\u{0924}\u{0941}\u{092E}",
        "\u{0906}\u{092A}", "\u{0915}\u{0932}", "\u{0906}\u{091C}", "\u{092A}\u{0930}\u{0938}\u{094B}\u{0902}",
        "\u{0938}\u{092C}", "\u{0915}\u{094B}\u{0908}", "\u{091F}\u{0940}\u{092E}", "\u{0913}\u{0915}\u{0947}",
        "\u{0928}\u{0939}\u{0940}\u{0902}", "\u{0915}\u{094D}\u{092F}\u{093E}", "\u{0914}\u{0930}",
        "\u{090F}\u{091C}\u{0947}\u{0902}\u{0921}\u{093E}", "\u{0930}\u{093F}\u{092A}\u{094B}\u{0930}\u{094D}\u{091F}",
        "\u{092C}\u{091C}\u{091F}", "\u{092E}\u{0940}\u{091F}\u{093F}\u{0902}\u{0917}", "\u{0921}\u{0947}\u{0915}"
    ])

    /// Weekdays, months and relative day words. A written minutes sentence may use one only when its source does,
    /// so the discussion and summary writers never add a date.
    static let calendarWords: Set<String> = HindiText.weekdays.union(HindiText.months)
        .union(["today", "tomorrow", "yesterday", "tonight", "week", "month", "year"])
}
