import Foundation
import os

/// The one logging entry point. File names and paths are logged `.private`, so they are redacted
/// in logs collected from other machines.
public enum Log {
    public static let subsystem = "com.uptospeed.glblook"

    public static func logger(_ category: String) -> Logger {
        Logger(subsystem: subsystem, category: category)
    }
}
