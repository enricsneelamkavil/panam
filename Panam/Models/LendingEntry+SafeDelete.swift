import Foundation
import SwiftData

/// Deletes a LendingEntry only after clearing any SplitAllocation still
/// pointing at it. SplitAllocation.lendingEntry declares a one-directional
/// cascade (deleting the *allocation* deletes its auto-created entry — see
/// SplitAllocation's own doc comment), but nothing runs the other way: a
/// plain `context.delete(entry)` here leaves that allocation's
/// `lendingEntry` dangling, and later reading a property off it (e.g.
/// showing the split's linked entry on its original transaction) crashes
/// with "This model instance was invalidated because its backing data
/// could no longer be found in the store". See LendingEntryOrphanCleanup
/// for the one-time backfill that corrects the orphans this already
/// caused before this helper existed.
///
/// Call this instead of `context.delete(entry)` anywhere a standalone
/// LendingEntry can be removed (currently only PersonDetailView's
/// deleteEntries). Person's own cascade-delete of its `entries` isn't
/// routed through this — SwiftData handles that cascade internally, so
/// there's no per-entry call site to intercept there — which is exactly
/// why the orphan cleanup sweep exists alongside this, rather than relying
/// on this helper alone.
func safelyDelete(lendingEntry entry: LendingEntry, context: ModelContext) {
    for allocation in (try? context.fetch(FetchDescriptor<SplitAllocation>())) ?? []
    where allocation.lendingEntry === entry {
        allocation.lendingEntry = nil
    }

    context.delete(entry)
}
