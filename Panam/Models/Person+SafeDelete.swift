import Foundation
import SwiftData

/// Deletes a Person only after finding and clearing every other record's
/// relationship pointing at it. SwiftData doesn't declare an inverse for
/// most of these (RecurringPayment.person, SplitAllocation.person,
/// MoneyEvent.person), so a plain `context.delete(person)` leaves any of
/// those dangling — later reading `.name` (or any other property) off the
/// now-invalidated Person crashes with "This model instance was
/// invalidated because its backing data could no longer be found in the
/// store". See PersonOrphanCleanup for the one-time backfill that corrects
/// the orphans this already caused before this helper existed.
///
/// LendingEntry.person is the one Person relationship that's deliberately
/// left alone here: Person declares an explicit cascade inverse for it
/// (`@Relationship(deleteRule: .cascade, inverse: \LendingEntry.person)`),
/// so SwiftData already deletes every entry for this person as part of
/// this same call — that's the existing, intended behavior
/// (LendingLedgerView's delete flow relies on it), not something to nil
/// out first.
///
/// Call this instead of `context.delete(person)` anywhere a Person can be
/// removed (currently only LendingLedgerView).
func safelyDelete(person: Person, context: ModelContext) {
    for payment in (try? context.fetch(FetchDescriptor<RecurringPayment>())) ?? []
    where payment.person === person {
        payment.person = nil
    }

    for allocation in (try? context.fetch(FetchDescriptor<SplitAllocation>())) ?? []
    where allocation.person === person {
        allocation.person = nil
    }

    for event in (try? context.fetch(FetchDescriptor<MoneyEvent>())) ?? []
    where event.person === person {
        event.person = nil
    }

    context.delete(person)
}
