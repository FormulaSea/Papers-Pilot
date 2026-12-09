import Foundation
import UserNotifications

/// One daily study reminder at a time the student picks. It is scheduled on the
/// phone itself, so it arrives without a connection.
enum Reminders {
    private static let requestID = "pp.daily.reminder"
    private static let defaults = UserDefaults.standard

    static var isOn: Bool { defaults.bool(forKey: "pp_reminder_on") }

    static var hour: Int {
        defaults.object(forKey: "pp_reminder_hour") == nil ? 19 : defaults.integer(forKey: "pp_reminder_hour")
    }

    static var minute: Int { defaults.integer(forKey: "pp_reminder_minute") }

    static var time: Date {
        var parts = DateComponents()
        parts.hour = hour
        parts.minute = minute
        return Calendar.current.date(from: parts) ?? Date()
    }

    /// Asks for permission if needed. Returns false when notifications are not allowed.
    static func turnOn(at date: Date) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        var allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        if settings.authorizationStatus == .notDetermined {
            allowed = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
        if !allowed {
            defaults.set(false, forKey: "pp_reminder_on")
            return false
        }
        setTime(date)
        defaults.set(true, forKey: "pp_reminder_on")
        schedule()
        return true
    }

    static func setTime(_ date: Date) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        defaults.set(parts.hour ?? 19, forKey: "pp_reminder_hour")
        defaults.set(parts.minute ?? 0, forKey: "pp_reminder_minute")
        if isOn { schedule() }
    }

    static func turnOff() {
        defaults.set(false, forKey: "pp_reminder_on")
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [requestID])
    }

    /// Forgets the reminder and its wording (sign-out).
    static func reset() {
        turnOff()
        defaults.removeObject(forKey: "pp_reminder_body")
    }

    /// Keeps the reminder's wording in step with what is actually waiting.
    static func update(mistakes: Int, cardsDue: Int, nextTopic: String) {
        var parts: [String] = []
        if cardsDue > 0 { parts.append(cardsDue == 1 ? "1 concept card is due" : "\(cardsDue) concept cards are due") }
        if mistakes > 0 { parts.append(mistakes == 1 ? "1 question is waiting for a redo" : "\(mistakes) questions are waiting for a redo") }
        var body = parts.joined(separator: " and ")
        if !body.isEmpty { body += "." }
        if !nextTopic.isEmpty { body += (body.isEmpty ? "" : " ") + "Next on your plan: \(nextTopic)." }
        if body.isEmpty { body = "A few questions now keeps your streak going." }
        if body != defaults.string(forKey: "pp_reminder_body") {
            defaults.set(body, forKey: "pp_reminder_body")
            if isOn { schedule() }
        }
    }

    private static func schedule() {
        let content = UNMutableNotificationContent()
        content.title = "Time to practise"
        content.body = defaults.string(forKey: "pp_reminder_body") ?? "A few questions now keeps your streak going."
        content.sound = .default
        var when = DateComponents()
        when.hour = hour
        when.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
        let request = UNNotificationRequest(identifier: requestID, content: content, trigger: trigger)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [requestID])
        center.add(request)
    }
}
