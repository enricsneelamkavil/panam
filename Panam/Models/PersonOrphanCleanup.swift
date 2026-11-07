import Foundation
import SwiftData

/// One-time and startup backfill correcting orphaned Person relationship
/// pointers left behind by LendingLedgerView's delete flow before
/// Person+SafeDelete.swift existed — same shape as TransactionOrphanCleanup/
/// AccountOrphanCleanup, and the same reason: RecurringPayment.person,
/// SplitAllocation.person, and MoneyEvent.person have no inverse declared
/// on Person, so deleting a Person left any of those dangling, and later
/// reading a property off the stale reference crashes with "This model
/// instance was invalidated because its backing data could no longer be
/// found in the store".
///
/// Detection compares against a fresh, definitely-valid set of Person
/// `persistentModelID`s rather than a plain `!= nil` check — see
/// TransactionOrphanCleanup's doc comment for why that distinction matters
/// (identity metadata survives invalidation; attribute data doesn't).
enum PersonOrphanCleanup {
    private static let completionKey = "personOrphanCleanupComplete_v1"

    static func runIfNeeded(context: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: completionKey) else { return }

        let validPersonIDs = Set(
            ((try? context.fetch(FetchDescriptor<Person>())) ?? []).map(\.persistentModelID)
        )

        for payment in (try? context.fetch(FetchDescriptor<RecurringPayment>())) ?? [] {
            if let person = payment.person, !validPersonIDs.contains(person.persistentModelID) {
                payment.person = nil
            }
        }

        for allocation in (try? context.fetch(FetchDescriptor<SplitAllocation>())) ?? [] {
            if let person = allocation.person, !validPersonIDs.contains(person.persistentModelID) {
                allocation.person = nil
            }
        }

        for event in (try? context.fetch(FetchDescriptor<MoneyEvent>())) ?? [] {
            if let person = event.person, !validPersonIDs.contains(person.persistentModelID) {
                event.person = nil
            }
        }

        try? context.save()
        UserDefaults.standard.set(true, forKey: completionKey)
    }
}
