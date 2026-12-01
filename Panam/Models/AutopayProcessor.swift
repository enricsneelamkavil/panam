import Foundation
import SwiftData

extension RecurringOccurrence {
    /// Marks this occurrence paid: records the actual amount, creates the
    /// linked expense Transaction from the template's account/category, and
    /// applies the balance adjustment. Shared by manual mark-as-paid and autopay.
    ///
    /// For daily recurring payments marked on another date, the date defaults to
    /// the occurrence's `dueDate` (the day in the transaction line),
    /// not the day on which it was marked as paid.
    func markPaid(actualAmount: Double, on date: Date? = nil, context: ModelContext) {
        guard let payment = parent else { return }

        let paymentDate: Date
        if let date {
            paymentDate = date
        } else if payment.cadence == .daily {
            paymentDate = dueDate
        } else {
            paymentDate = .now
        }

        isPaid = true
        paidDate = paymentDate
        self.actualAmount = actualAmount

        let transaction = Transaction(
            amount: actualAmount,
            date: paymentDate,
            note: payment.name,
            type: .expense,
            account: payment.account,
            category: payment.category
        )
        context.insert(transaction)
        linkedTransaction = transaction
        payment.account?.applyTransaction(amount: actualAmount, type: .expense)
        MoneyEventSync.sync(paidRecurringOccurrence: self, context: context)
    }
}

enum AutopayProcessor {
    /// Pays every due-or-overdue unpaid occurrence whose template has autopay
    /// enabled, at the expected amount. Gated behind AutopayCoordinator's
    /// once-per-day claim (see PanamApp) — call sites must check
    /// `AutopayCoordinator.claimIfDue()` first, this function itself has no
    /// idempotency guard and would double-process if invoked twice.
    static func processAutopays(context: ModelContext) {
        let now = Date.now
        let descriptor = FetchDescriptor<RecurringOccurrence>(
            // isBounced is excluded here so a payment the user has flagged as
            // bounced stays untouched instead of being silently autopaid again
            // every day — without this, marking an occurrence bounced (which
            // never sets isPaid) left it eligible for reprocessing, and even
            // deleting the Transaction autopay created (which resets isPaid
            // back to false, see safelyDelete) would just have it recreated
            // on the next run.
            predicate: #Predicate { !$0.isPaid && !$0.isBounced && $0.dueDate <= now }
        )
        guard let dueOccurrences = try? context.fetch(descriptor) else { return }

        // isActive/isPaused can't be expressed in the #Predicate above (it
        // can only see RecurringOccurrence's own stored properties), so
        // it's checked here instead — otherwise a subscription cancelled
        // or paused after its last occurrence came due (Cancel/Pause only
        // delete *future* unpaid occurrences, see RecurringView) would get
        // silently autopaid despite no longer being active.
        for occurrence in dueOccurrences
        where occurrence.parent?.autopayEnabled == true
            && occurrence.parent?.isActive == true && occurrence.parent?.isPaused != true {
            // Dated to its own due date so catch-up runs after missed days
            // don't pile everything onto today.
            occurrence.markPaid(actualAmount: occurrence.expectedAmount,
                                on: occurrence.dueDate, context: context)
        }

        let investmentDescriptor = FetchDescriptor<InvestmentOccurrence>(
            // Same isBounced exclusion as above, for bounced SIP/MF contributions.
            predicate: #Predicate { !$0.isContributed && !$0.isBounced && !$0.isPaused && $0.dueDate <= now }
        )
        guard let dueInvestmentOccurrences = try? context.fetch(investmentDescriptor) else { return }

        for occurrence in dueInvestmentOccurrences
        where occurrence.parent?.autopayEnabled == true && occurrence.parent?.isActive == true && occurrence.parent?.isPaused != true {
            occurrence.markContributed(actualAmount: occurrence.expectedAmount,
                                       on: occurrence.dueDate, context: context)
        }

        try? context.save()
    }
}
