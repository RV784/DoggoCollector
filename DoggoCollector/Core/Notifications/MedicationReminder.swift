//
//  MedicationReminder.swift
//  DoggoCollector
//
//  The only place UNUserNotificationCenter is touched. An ongoing medicine
//  uses one repeating trigger, so the app stays inside iOS's 64-request cap
//  even with many dogs; a course with an end date uses one request per dose.
//

import Foundation
import UserNotifications

enum MedicationReminder {
    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Cancels any existing request for this schedule first, then registers
    /// new ones. Content names only what the user themselves typed
    /// (drug/dosage) — never a suggestion.
    ///
    /// An ongoing medicine gets one repeating trigger. A repeating trigger
    /// can't stop by itself, so a course with an end date gets one request per
    /// dose instead; otherwise it would go on asking for doses after the last.
    static func schedule(for schedule: MedicationSchedule, dogName: String) {
        cancel(schedule)

        let content = UNMutableNotificationContent()
        content.title = "Time for \(dogName)'s \(schedule.drugName)"
        content.body = "\(schedule.dosage) — every \(schedule.frequencyHours) hours. Scout's on it with you."
        content.sound = .default

        let interval = TimeInterval(schedule.frequencyHours) * 3600
        let ids = identifiers(of: schedule)
        func add(_ identifier: String, after seconds: TimeInterval, repeats: Bool) {
            UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: identifier, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: repeats)
            ))
        }
        guard let end = schedule.endDate else { return add(ids[0], after: interval, repeats: true) }
        for dose in 0..<remindersLeft(until: end, every: interval) {
            add(ids[dose + 1], after: Double(dose + 1) * interval, repeats: false)
        }
    }

    /// iOS keeps 64 pending requests for the whole app. Giving a dose starts
    /// the count again, so this only bites if nobody opens the app for 20 doses.
    private static let maxPerCourse = 20

    static func remindersLeft(until end: Date, every interval: TimeInterval, now: Date = .now) -> Int {
        min(max(Int(end.timeIntervalSince(now) / interval), 0), maxPerCourse)
    }

    /// Every identifier one schedule may have used: "med-…", then "med-…#1", ….
    private static func identifiers(of schedule: MedicationSchedule) -> [String] {
        let id = schedule.notificationIdentifier
        return [id] + (1...maxPerCourse).map { "\(id)#\($0)" }
    }

    static func cancel(_ schedule: MedicationSchedule) {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: identifiers(of: schedule))
    }

    static func cancelAll(for dog: CaughtDog) {
        for schedule in dog.medicationSchedules ?? [] { cancel(schedule) }
    }

    /// A time-interval trigger's first fire is `interval` from *registration*
    /// — re-registering at dose time re-anchors the chain to the real last
    /// dose, so a late dose honestly pushes the next reminder instead of
    /// nagging on the stale cadence. Called on every give-dose tap.
    static func reanchor(_ schedule: MedicationSchedule, dogName: String) {
        self.schedule(for: schedule, dogName: dogName)
    }

    /// Reconciliation — run from a `.task` on `CollectionView` (fires on
    /// every app launch/return to home). Cancels reminders that no longer
    /// warrant one (schedule deleted/ended, or its ward archived — though
    /// `CardDetailView.archiveWard` already calls `cancelAll` directly for
    /// immediacy) and re-registers any active schedule missing a pending
    /// request (permission granted after the fact, restore from backup).
    static func sweep(dogs: [CaughtDog]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("med-") }
        func scheduleID(of identifier: String) -> String { String(identifier.prefix { $0 != "#" }) }
        let pendingSchedules = Set(pending.map(scheduleID(of:)))

        var validIdentifiers: Set<String> = []
        var toRegister: [(schedule: MedicationSchedule, dogName: String)] = []

        for dog in dogs where dog.isActiveWard {
            for schedule in dog.activeMedicationSchedules {
                validIdentifiers.insert(schedule.notificationIdentifier)
                if !pendingSchedules.contains(schedule.notificationIdentifier) {
                    toRegister.append((schedule, dog.name))
                }
            }
        }

        let stale = pending.filter { !validIdentifiers.contains(scheduleID(of: $0)) }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }

        for entry in toRegister {
            self.schedule(for: entry.schedule, dogName: entry.dogName)
        }
    }
}
