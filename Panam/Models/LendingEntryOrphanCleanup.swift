import Foundation
import SwiftData

/// One-time and startup backfill correcting orphaned SplitAllocation.
/// lendingEntry pointers left behind by PersonDetailView's delete-entry
/// flow (and by a Person's own cascade-delete of its entries — see
/// LendingEntry+SafeDelete's doc comment for why that path can't be
/// intercepted directly) before LendingEntry+SafeDelete.swift existed.
///
/// Detection compares against a fresh, definitely-valid set of
/// LendingEntry `persistentModelID`s rather than a plain `!= nil` check —
/// see TransactionOrphanCleanup's doc comment for why that distinction
/// matters (identity metadata survives invalidation; attribute data
/// doesn't).
enum LendingEntryOrphanCleanup {
    private static let completionKey = "lendingEntryOrphanCleanupComplete_v1"

    static func runIfNeeded(context: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: completionKey) else { return }

        let validLendingEntryIDs = Set(
            ((try? context.fetch(FetchDescriptor<LendingEntry>())) ?? []).map(\.persistentModelID)
        )

        for allocation in (try? context.fetch(FetchDescriptor<SplitAllocation>())) ?? [] {
            if let entry = allocation.lendingEntry, !validLendingEntryIDs.contains(entry.persistentModelID) {
                allocation.lendingEntry = nil
            }
        }

        try? context.save()
        UserDefaults.standard.set(true, forKey: completionKey)
    }
}
