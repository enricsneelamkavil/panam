//
//  PanamApp.swift
//  Panam
//

import SwiftUI
import SwiftData
import GoogleSignIn
import UserNotifications

/// The one piece of app-delegate-era API SwiftUI's App protocol has no
/// direct equivalent for: handleEventsForBackgroundURLSession only ever
/// gets called on a real UIApplicationDelegate, so this exists purely to
/// receive it and hand the completion handler off to
/// BackgroundDownloadManager — see that type's doc comment for what
/// happens with it from there. Nothing else about app launch runs through
/// here; PanamApp.init() and .task below still own that.
final class PanamAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == BackgroundDownloadManager.sessionIdentifier else {
            // Not our session (nothing else in Panam uses a background
            // URLSession) — still have to call the handler, just nothing
            // to stash it against.
            completionHandler()
            return
        }
        BackgroundDownloadManager.shared.backgroundCompletionHandler = completionHandler
    }
}

@main
struct PanamApp: App {
    @UIApplicationDelegateAdaptor(PanamAppDelegate.self) private var appDelegate

    @Environment(\.scenePhase) private var scenePhase

    /// authMode is a real stored property (see AuthState), so the login
    /// gate below reacts directly to it — no separate manually-flipped
    /// @State flag needed the way the old single-flag design required.
    @State private var authState: AuthState
    @State private var privacyState = PrivacyState()
    @State private var gmailAuth = GmailAuthManager()
    @State private var emailFetchCoordinator = EmailFetchCoordinator.shared
    @State private var tabNavigation = TabNavigationState()
    @State private var backgroundedAt: Date?
    @State private var restoreState = RestoreState.shared

    @AppStorage(AppSettings.biometricLockEnabledKey)
    private var biometricLockEnabled = AppSettings.biometricLockEnabledDefault

    @AppStorage(AppSettings.autoLockMinutesKey)
    private var autoLockMinutes = AppSettings.autoLockMinutesDefault

    var sharedModelContainer: ModelContainer {
        SharedModelContainer.main
    }

    init() {
        // Set before any notification could possibly fire — the fetch-
        // complete notification can arrive within moments of launch if a
        // background download resumed and finished right away, and the
        // delegate has to already be in place for willPresent's
        // foreground-banner override (see NotificationManager) to apply.
        UNUserNotificationCenter.current().delegate = NotificationManager.shared

        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: GmailAuthManager.clientID)
        // Must run before AuthState() below reads its persisted authMode —
        // carries an existing user's legacy Google-only login forward so
        // this restructure doesn't log anyone out or re-prompt them.
        AuthModeBackfill.runIfNeeded()
        _authState = State(initialValue: AuthState())
        CategorySeeder.seedIfNeeded(sharedModelContainer.mainContext)
        MoneyEventMigration.runOneTimeMigration(context: sharedModelContainer.mainContext)
        MoneyEventMigration.runSourceTransactionBackfillIfNeeded(context: sharedModelContainer.mainContext)
        MoneyEventMigration.runInvestmentSourceBackfillIfNeeded(context: sharedModelContainer.mainContext)
        BackupIDBackfill.runIfNeeded(context: sharedModelContainer.mainContext)
        TransactionOrphanCleanup.runIfNeeded(context: sharedModelContainer.mainContext)
        AccountOrphanCleanup.runIfNeeded(context: sharedModelContainer.mainContext)
        PersonOrphanCleanup.runIfNeeded(context: sharedModelContainer.mainContext)
        LendingEntryOrphanCleanup.runIfNeeded(context: sharedModelContainer.mainContext)

        // Registration must happen unconditionally, before launch finishes,
        // regardless of whether auto-backup is currently toggled on —
        // BGTaskScheduler requires it every launch. scheduleNext() is the
        // part that actually no-ops when the setting is off.
        BackgroundBackupScheduler.register(container: sharedModelContainer)
        BackgroundBackupScheduler.scheduleNext()
        AutoEmailFetchScheduler.register(container: sharedModelContainer)
        AutoEmailFetchScheduler.scheduleNext()
    }

    /// The foreground half of auto-backup's two independent triggers — see
    /// AutoBackupCoordinator's doc comment. Since iOS never runs arbitrary
    /// app code while fully closed, this can only actually fire the next
    /// time the app is opened (cold launch or resumed from background) on
    /// or after the configured hour; it's a reliable backstop for
    /// BackgroundBackupScheduler's opportunistic BGTaskScheduler runs, not
    /// a true background schedule on its own.
    private func runAutoBackupIfDue() async {
        guard AutoBackupCoordinator.claimIfDue() else { return }
        await DriveBackupManager().backupNow(context: sharedModelContainer.mainContext)
    }

    /// Autopay's once-per-day counterpart to runAutoBackupIfDue above, same
    /// two-trigger shape (.task for cold launch, scenePhase .active as the
    /// backstop) gated by AutopayCoordinator instead of AutoBackupCoordinator
    /// — see that type's doc comment. Synchronous, unlike the backup version,
    /// since AutopayProcessor does no async work of its own.
    private func runAutopayIfDue() {
        guard AutopayCoordinator.claimIfDue() else { return }
        AutopayProcessor.processAutopays(context: sharedModelContainer.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if authState.authMode == .none {
                    // One-time gate, ahead of everything else — no Face ID
                    // flow, no ContentView, until a choice is made here.
                    LoginGateView(authState: authState, gmailAuth: gmailAuth)
                } else {
                    ZStack {
                        // Always mounted, even while locked — the lock screen is a
                        // pure overlay so switching tabs/scroll position isn't lost
                        // each time the app locks and unlocks.
                        if restoreState.isRestoring {
                            // Unmounts every view holding live SwiftData
                            // models while a backup restore deletes and
                            // repopulates the store — see
                            // DriveBackupManager.restore.
                            VStack(spacing: 12) {
                                ProgressView()
                                Text("Restoring backup…")
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ContentView()
                        }

                        if biometricLockEnabled && !authState.isUnlocked {
                            AppLockView(authState: authState)
                                .transition(.opacity)
                        }
                    }
                }
            }
            .environment(privacyState)
            .environment(gmailAuth)
            .environment(authState)
            .environment(emailFetchCoordinator)
            .environment(tabNavigation)
            .onOpenURL { url in
                GIDSignIn.sharedInstance.handle(url)
            }
            .task {
                // Independent of GIDSignIn/Gmail entirely — doesn't need to
                // wait for restorePreviousSignIn below, unlike the
                // statement check. Covers plain cold launch; the scenePhase
                // .active case further down is the backstop for resuming
                // from background, mirroring runAutoBackupIfDue's two
                // triggers exactly (see AutopayCoordinator).
                runAutopayIfDue()
                Task { await AutoEmailFetchScheduler.fetchIfDue(container: sharedModelContainer) }

                // Silently restores GIDSignIn's session (for
                // gmailAuth.signedInEmail) — irrelevant to authState.authMode
                // above, which is gated purely on the persisted Keychain
                // value. So a returning user skips straight past this
                // regardless of whether restoration succeeds, fails, or
                // never gets a chance to run offline. Once restoration
                // finishes (or fails), kick off the once-per-launch
                // automatic statement check — it needs a valid Gmail
                // session (or harmlessly no-ops without one) so it has to
                // wait for this rather than racing it.
                gmailAuth.restorePreviousSignIn {
                    Task {
                        await StatementAutoFetchProcessor.runIfNeeded(context: sharedModelContainer.mainContext)
                    }
                    Task {
                        // Also covers plain cold launch, not just resuming
                        // from background — the scenePhase .active case
                        // below only fires on a *transition*, which a fresh
                        // launch's initial state isn't.
                        await runAutoBackupIfDue()
                    }
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .background:
                    backgroundedAt = .now
                    // Relock immediately on background so the multitasking app
                    // switcher preview never shows unprotected financial data.
                    if biometricLockEnabled {
                        authState.isUnlocked = false
                    }

                case .active:
                    // Cold launch bypasses this (backgroundedAt stays nil) —
                    // authState starts locked anyway, so Face ID prompts
                    // immediately on first view appear.
                    if let bgTime = backgroundedAt {
                        let elapsedMinutes = Date.now.timeIntervalSince(bgTime) / 60.0
                        if biometricLockEnabled && elapsedMinutes >= Double(autoLockMinutes) {
                            authState.isUnlocked = false
                        }
                    }
                    backgroundedAt = nil

                    // Backstops for resuming from background on/after the due
                    // hour — see runAutopayIfDue's and runAutoBackupIfDue's
                    // doc comments.
                    runAutopayIfDue()
                    Task {
                        await runAutoBackupIfDue()
                    }
                    Task {
                        await AutoEmailFetchScheduler.fetchIfDue(container: sharedModelContainer)
                    }

                case .inactive:
                    break

                @unknown default:
                    break
                }
            }
        }
        .modelContainer(sharedModelContainer)
    }
}
