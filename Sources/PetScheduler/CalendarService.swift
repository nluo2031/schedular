import AppKit
import EventKit
import Observation
import SwiftUI
import PetCore

/// Bridges the macOS calendar database (EventKit) and the Store (DESIGN.md §8, milestone 7b).
///
/// - Reads: events from the calendars the user marks as "busy" become `FixedEvent`s, which the
///   planner schedules around.
/// - Writes: the current plan is mirrored into a separate "Pet Scheduler" calendar. If that
///   calendar lives in the Google account (System Settings → Internet Accounts), macOS syncs it
///   to Google Calendar for us: no OAuth, no Google API.
///
/// EventKit talks to the same local database the Calendar app uses; Google/iCloud sync happens
/// in the background, outside our process.
@Observable
@MainActor
final class CalendarService {
    enum Access { case notDetermined, granted, denied }

    /// One row in the "which calendars count as busy" list.
    struct CalendarChoice: Identifiable {
        let id: String          // EKCalendar.calendarIdentifier
        let title: String
        let sourceTitle: String // account name, e.g. "you@gmail.com" or "iCloud"
        let color: Color
        let isBusy: Bool
    }

    static let petCalendarTitle = "Pet Scheduler"
    /// Marker in each written event's notes, so a block can be traced back to its task.
    static let notesMarker = "pet-scheduler-task:"

    private enum Keys {
        static let busyIDs = "calendar.busyCalendarIDs"
        static let busyChoiceMade = "calendar.busyChoiceMade"
        static let writePlan = "calendar.writePlan"
        static let petCalendarID = "calendar.petCalendarID"
        /// true = I chose the plan calendar in the picker; never auto-switch away from it.
        static let petCalendarPicked = "calendar.petCalendarPicked"
    }

    private(set) var access: Access
    /// Short friendly status for the UI: "Synced 6 blocks · 2:14 PM" or an error.
    private(set) var syncStatus: String?
    private(set) var calendars: [CalendarChoice] = []
    private(set) var writeEnabled: Bool
    /// Calendars the plan could be written to (picker), and where it's going right now.
    private(set) var planCalendars: [CalendarChoice] = []
    private(set) var planCalendarID: String?
    /// e.g. "Pet Scheduler · you@andrew.cmu.edu"
    private(set) var planCalendarLabel: String?
    /// false = only iCloud / On My Mac: nothing will reach Google Calendar.
    private(set) var hasSyncedAccount = true
    /// The plan goes to a calendar that isn't in a synced (Google/Exchange) account.
    var planIsLocalOnly: Bool {
        guard let id = planCalendarID, let c = eventStore.calendar(withIdentifier: id) else { return false }
        return !isGoogle(c.source)
    }

    @ObservationIgnored private let store: Store
    /// One EKEventStore for the app's lifetime: it's expensive to create, and objects fetched
    /// from one store can't be saved through another.
    @ObservationIgnored private let eventStore = EKEventStore()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var isActive = false
    // Kept alive for the app's lifetime (AppDelegate owns this service), so never removed.
    @ObservationIgnored private var refreshTimer: Timer?
    @ObservationIgnored private var changeObserver: NSObjectProtocol?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    /// What we last wrote, so an unchanged plan doesn't rewrite the calendar.
    @ObservationIgnored private var lastSynced: Set<BlockKey>?

    init(store: Store) {
        self.store = store
        access = Self.currentAccess()
        // object(forKey:) is nil if never set → default ON.
        writeEnabled = defaults.object(forKey: Keys.writePlan) as? Bool ?? true
    }

    // MARK: - Access

    private static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted   // same raw value as the pre-macOS-14 `.authorized`
        case .notDetermined: .notDetermined
        // .denied, .restricted (parental controls/MDM) and .writeOnly. Write-only isn't enough:
        // we must read events to find free time.
        default: .denied
        }
    }

    /// Called at launch. Never prompts: if access was granted before, start working; otherwise
    /// wait for the user to tap "Connect" so the permission dialog isn't a surprise.
    func start() {
        if access == .granted { activate() }
    }

    /// Shows the system permission prompt (only the first time; later calls return the saved
    /// answer immediately). Requires NSCalendarsFullAccessUsageDescription in Info.plist, which
    /// is why this only works in the .app bundle; a bare binary gets killed by TCC.
    func connect() async {
        do {
            _ = try await eventStore.requestFullAccessToEvents()
        } catch {
            NSLog("PetScheduler: calendar access request failed: \(error)")
        }
        access = Self.currentAccess()
        if access == .granted { activate() }
    }

    func openPrivacySettings() {
        // Deep link into System Settings → Privacy & Security → Calendars.
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    /// One-time setup after access is granted: listeners, timer, first fetch and sync.
    private func activate() {
        guard !isActive else { return }
        isActive = true

        // EKEventStoreChanged fires for ANY change to the calendar database: our own writes,
        // edits in Calendar.app, or a Google sync arriving. It carries no details, so we just
        // refetch. queue: .main runs the block on the main thread, which we assert below.
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }

        // Safety net for changes that don't post a notification (and for "today" rolling over).
        let t = Timer(timeInterval: 5 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        refreshTimer = t

        observePlan()
        refresh()
        scheduleSync()
    }

    // MARK: - Reading fixed events

    /// Re-reads calendars and events. Cheap enough to call whenever the panel/window appears.
    func refresh() {
        access = Self.currentAccess()
        // Access may have been granted in System Settings while we were running.
        if access == .granted && !isActive { activate(); return }
        guard access == .granted else { return }

        reloadCalendarList()
        let events = fetchFixedEvents()
        // Only touch the store if something changed. Every setFixedEvents replans, and a replan
        // can trigger a sync whose writes post EKEventStoreChanged again: skipping no-op updates
        // stops that from becoming a loop.
        if events != store.fixedEvents {
            store.setFixedEvents(events)
        }
    }

    private func fetchFixedEvents() -> [FixedEvent] {
        let busy = busyCalendars()
        // Careful: passing an EMPTY array here is fine, but passing nil means "all calendars".
        // If the user unchecked everything, there are simply no fixed events.
        guard !busy.isEmpty else { return [] }

        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        let days = store.planSettings.horizonDays + 1
        guard let end = cal.date(byAdding: .day, value: days, to: startOfToday) else { return [] }

        // EventKit expands recurring events into one EKEvent per occurrence in the range.
        let predicate = eventStore.predicateForEvents(withStart: startOfToday, end: end, calendars: busy)
        return eventStore.events(matching: predicate).filter { !Self.isOurs($0) }.map { ev in
            // Occurrences of a recurring event share one eventIdentifier, so add the start time
            // to keep ids unique (SwiftUI lists and diffing need that).
            let base = ev.eventIdentifier ?? ev.calendarItemIdentifier
            return FixedEvent(id: "\(base)@\(Int(ev.startDate.timeIntervalSince1970))",
                              title: ev.title ?? "Busy",
                              start: ev.startDate, end: ev.endDate, isAllDay: ev.isAllDay)
        }
        .sorted { $0.start < $1.start }
    }

    // MARK: - Which calendars are busy

    /// A calendar meant only for the plan ("Pet Scheduler", or a near-miss like "pet schedular").
    /// Hidden from the busy list. The plan can also go to any other calendar (picker).
    static func looksLikePetCalendar(_ title: String) -> Bool {
        title.lowercased().filter(\.isLetter).hasPrefix("petsched")
    }

    private func isPetCalendar(_ c: EKCalendar) -> Bool {
        Self.looksLikePetCalendar(c.title)
    }

    /// Default when the user hasn't chosen: everything except birthdays and subscribed
    /// calendars (holidays, sports schedules…), which aren't things you actually attend.
    private func isBusyByDefault(_ c: EKCalendar) -> Bool {
        c.type != .birthday && c.type != .subscription
    }

    private func isBusy(_ c: EKCalendar) -> Bool {
        // Our own calendar is never busy, or the plan would schedule around itself.
        if isPetCalendar(c) { return false }
        if defaults.bool(forKey: Keys.busyChoiceMade) {
            return Set(defaults.stringArray(forKey: Keys.busyIDs) ?? []).contains(c.calendarIdentifier)
        }
        return isBusyByDefault(c)
    }

    private func busyCalendars() -> [EKCalendar] {
        eventStore.calendars(for: .event).filter(isBusy)
    }

    private func reloadCalendarList() {
        hasSyncedAccount = eventStore.sources.contains(where: isGoogle)
        let current = findPetCalendar()
        planCalendarID = current?.calendarIdentifier
        planCalendarLabel = current.map { "\($0.title) · \($0.source.title)" }
        planCalendars = eventStore.calendars(for: .event)
            .filter { $0.allowsContentModifications && $0.type != .birthday && $0.type != .subscription }
            .sorted { (isPetCalendar($0) ? 0 : 1, $0.source.title, $0.title) < (isPetCalendar($1) ? 0 : 1, $1.source.title, $1.title) }
            .map { c in
                CalendarChoice(id: c.calendarIdentifier, title: c.title, sourceTitle: c.source.title,
                               color: Color(nsColor: c.color ?? .gray), isBusy: false)
            }
        calendars = eventStore.calendars(for: .event)
            .filter { !isPetCalendar($0) }
            .sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) }
            .map { c in
                CalendarChoice(id: c.calendarIdentifier, title: c.title, sourceTitle: c.source.title,
                               color: Color(nsColor: c.color ?? .gray), isBusy: isBusy(c))
            }
    }

    func setBusy(_ calendarID: String, _ busy: Bool) {
        // First explicit choice: freeze the current defaults into a saved set, then edit it.
        var ids = Set(busyCalendars().map(\.calendarIdentifier))
        if busy { ids.insert(calendarID) } else { ids.remove(calendarID) }
        defaults.set(Array(ids), forKey: Keys.busyIDs)
        defaults.set(true, forKey: Keys.busyChoiceMade)
        refresh()
    }

    // MARK: - Writing the plan

    /// Picker choice. Moves the upcoming blocks: deletes ours from the old calendar, writes
    /// them to the new one.
    func setPlanCalendar(_ id: String) {
        guard id != planCalendarID else { return }
        if let old = findPetCalendar() {
            do { try removeFutureEvents(in: old, now: Date()); try eventStore.commit() }
            catch { eventStore.reset() }
        }
        defaults.set(id, forKey: Keys.petCalendarID)
        defaults.set(true, forKey: Keys.petCalendarPicked)
        lastSynced = nil
        reloadCalendarList()
        syncIfNeeded()
    }

    func openInternetAccounts() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func openCreateGoogleCalendar() {
        if let url = URL(string: "https://calendar.google.com/calendar/u/0/r/settings/createcalendar") {
            NSWorkspace.shared.open(url)
        }
    }

    func setWriteEnabled(_ on: Bool) {
        writeEnabled = on
        defaults.set(on, forKey: Keys.writePlan)
        lastSynced = nil
        if on {
            syncIfNeeded()
        } else {
            // Turning it off removes upcoming blocks so stale ones don't linger in Google
            // Calendar. Past blocks stay as history.
            do {
                if let cal = findPetCalendar() {
                    try removeFutureEvents(in: cal, now: Date())
                    try eventStore.commit()
                }
                syncStatus = "Not writing to your calendar"
            } catch {
                eventStore.reset()
                NSLog("PetScheduler: clearing plan from calendar failed: \(error)")
                syncStatus = "Couldn't clear old blocks: \(error.localizedDescription)"
            }
        }
    }

    /// Re-arms itself on every change. withObservationTracking's onChange fires only ONCE, and
    /// fires *before* the new value is stored (willSet), so we hop to a Task: by the time it
    /// runs, `store.plan` holds the new value and we can register again.
    private func observePlan() {
        withObservationTracking {
            _ = store.plan
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observePlan()
                self?.scheduleSync()
            }
        }
    }

    /// Debounce: a burst of store edits (typing, several taps) causes a single write ~2s later.
    private func scheduleSync() {
        syncTask?.cancel()
        syncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.syncIfNeeded()
        }
    }

    /// What identifies a block for "did the plan change?". PlannedBlock.id is regenerated on
    /// every replan, so it can't be used. Times are rounded to the minute so a planner that
    /// starts a block at "now" doesn't look like a new plan every few seconds.
    private struct BlockKey: Hashable {
        let taskID: UUID
        let start: Int
        let end: Int
        init(_ b: PlannedBlock) {
            taskID = b.taskID
            start = Int(b.start.timeIntervalSince1970 / 60)
            end = Int(b.end.timeIntervalSince1970 / 60)
        }
    }

    private enum SyncError: LocalizedError {
        case noCalendar
        var errorDescription: String? { "couldn't find or create the Pet Scheduler calendar" }
    }

    private func syncIfNeeded() {
        guard access == .granted, writeEnabled, let plan = store.plan else { return }
        let now = Date()
        let blocks = plan.blocks.filter { $0.end > now }
        let keys = Set(blocks.map(BlockKey.init))
        guard keys != lastSynced else { return }

        do {
            guard let cal = findPetCalendar() ?? createPetCalendar() else { throw SyncError.noCalendar }
            try removeFutureEvents(in: cal, now: now)
            for block in blocks {
                let ev = EKEvent(eventStore: eventStore)
                ev.calendar = cal
                ev.title = "🐾 " + (store.task(block.taskID)?.title ?? "Task")
                ev.startDate = block.start
                ev.endDate = block.end
                ev.notes = Self.notesMarker + block.taskID.uuidString
                ev.alarms = nil   // no pings; the pet does the nudging
                // commit: false batches all changes; the single commit() below writes them in
                // one go (one database transaction, one EKEventStoreChanged).
                try eventStore.save(ev, span: .thisEvent, commit: false)
            }
            try eventStore.commit()
            lastSynced = keys
            if planCalendarID != cal.calendarIdentifier { reloadCalendarList() }
            let n = blocks.count
            syncStatus = "Synced \(n) block\(n == 1 ? "" : "s") · \(now.formatted(date: .omitted, time: .shortened))"
        } catch {
            // Throw away the half-done batch so it can't be committed by a later call.
            eventStore.reset()
            NSLog("PetScheduler: calendar sync failed: \(error)")
            syncStatus = "Sync failed: \(error.localizedDescription)"
        }
    }

    /// Deletes our events that haven't ended yet. Ones in the past are kept as a history of
    /// what was planned. Only events the app wrote (notes marker) are touched, so picking a
    /// calendar that also holds real events is safe.
    private func removeFutureEvents(in cal: EKCalendar, now: Date) throws {
        let start = now.addingTimeInterval(-24 * 3600)   // catches blocks in progress
        let end = now.addingTimeInterval(Double(store.planSettings.horizonDays + 30) * 24 * 3600)
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: [cal])
        for ev in eventStore.events(matching: predicate) where ev.endDate > now && Self.isOurs(ev) {
            try eventStore.remove(ev, span: .thisEvent, commit: false)
        }
    }

    static func isOurs(_ ev: EKEvent) -> Bool {
        ev.notes?.contains(notesMarker) ?? false
    }

    // MARK: - The "Pet Scheduler" calendar

    /// 1. A calendar I picked myself always wins.
    /// 2. Otherwise a pet-looking calendar in a synced (Google) account: Google often refuses
    ///    calendars created over CalDAV, so the app may have fallen back to iCloud earlier;
    ///    once the user makes one on the web, switch to it. Names are matched loosely
    ///    ("Pet Schedular" counts), because exact-name matching broke on a typo.
    /// 3. Then the saved (auto-chosen) one, then any pet-looking one.
    private func findPetCalendar() -> EKCalendar? {
        let writable = eventStore.calendars(for: .event).filter(\.allowsContentModifications)
        let saved = defaults.string(forKey: Keys.petCalendarID)
            .flatMap { id in writable.first { $0.calendarIdentifier == id } }
        if defaults.bool(forKey: Keys.petCalendarPicked), let saved { return saved }
        let matches = writable.filter(isPetCalendar)
        if let google = matches.first(where: { isGoogle($0.source) }) {
            defaults.set(google.calendarIdentifier, forKey: Keys.petCalendarID)
            return google
        }
        if let saved { return saved }
        let found = matches.first
        if let found { defaults.set(found.calendarIdentifier, forKey: Keys.petCalendarID) }
        return found
    }

    private func createPetCalendar() -> EKCalendar? {
        // Try each candidate account in order: some servers refuse new calendars over CalDAV,
        // so a failure just moves on to the next one.
        for source in candidateSources() {
            let c = EKCalendar(for: .event, eventStore: eventStore)
            c.title = Self.petCalendarTitle
            c.cgColor = CGColor(red: 0.16, green: 0.68, blue: 0.66, alpha: 1)   // teal
            c.source = source
            do {
                try eventStore.saveCalendar(c, commit: true)
                defaults.set(c.calendarIdentifier, forKey: Keys.petCalendarID)
                NSLog("PetScheduler: created calendar in \(source.title)")
                return c
            } catch {
                NSLog("PetScheduler: couldn't create calendar in \(source.title): \(error)")
            }
        }
        return nil
    }

    /// An EKSource is an account (iCloud, Google, "On My Mac"…). A Google account added in
    /// Internet Accounts shows up as a CalDAV source titled with the email address, which for
    /// school/work Google accounts (e.g. @andrew.cmu.edu) contains neither "google" nor
    /// "gmail". So: any CalDAV or Exchange account other than iCloud counts.
    private func isGoogle(_ s: EKSource) -> Bool {
        (s.sourceType == .calDAV || s.sourceType == .exchange) && s.title.lowercased() != "icloud"
    }

    private func candidateSources() -> [EKSource] {
        var out: [EKSource] = []
        func add(_ s: EKSource?) {
            if let s, !out.contains(where: { $0.sourceIdentifier == s.sourceIdentifier }) { out.append(s) }
        }
        eventStore.sources.filter(isGoogle).forEach(add)
        add(eventStore.defaultCalendarForNewEvents?.source)
        eventStore.sources.filter { $0.sourceType == .local }.forEach(add)
        return out
    }
}
