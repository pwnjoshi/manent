import Foundation

/// The OSLog subsystem for every engine logger. It matches the app's, so Console shows one stream
/// that can be split by category (Analysis, Translation, speech, models).
enum EngineLog {
    static let subsystem = "com.manent.app"
}
