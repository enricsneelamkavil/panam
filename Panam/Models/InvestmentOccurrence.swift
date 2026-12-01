import Foundation
import SwiftData

@Model
final class InvestmentOccurrence {
    /// See Account.backupID.
    var backupID: UUID = UUID()
    var dueDate: Date
    var expectedAmount: Double
    var actualAmount: Double?
    var isContributed: Bool
    var contributedDate: Date?
    var isBounced: Bool = false
    var bouncedDate: Date?
    var isPaused: Bool = false
    var pausedDate: Date?
    var linkedTransaction: Transaction?
    var parent: Investment?

    init(dueDate: Date, expectedAmount: Double, parent: Investment? = nil) {
        self.dueDate = dueDate
        self.expectedAmount = expectedAmount
        self.isContributed = false
        self.parent = parent
    }
}

extension InvestmentOccurrence {
    /// Marks this occurrence contributed: records the actual amount, creates
    /// the linked expense Transaction against the parent investment's account
    /// with the preset "Investment" category, and applies the balance
    /// adjustment. Same pattern as RecurringOccurrence.markPaid.
    ///
    /// For daily investments marked on another date, the date defaults to
    /// the occurrence's `dueDate` (the day in the transaction line),
    /// not the day on which it was marked as contributed.
    func markContributed(actualAmount: Double, on date: Date? = nil, context: ModelContext) {
        guard let investment = parent else { return }

        let contributionDate: Date
        if let date {
            contributionDate = date
        } else if investment.cadence == .daily {
            contributionDate = dueDate
        } else {
            contributionDate = .now
        }

        isContributed = true
        contributedDate = contributionDate
        self.actualAmount = actualAmount

        let descriptor = FetchDescriptor<Category>(
            predicate: #Predicate { $0.name == "Investment" }
        )
        let category = try? context.fetch(descriptor).first

        let transaction = Transaction(
            amount: actualAmount,
            date: contributionDate,
            note: investment.name,
            type: .expense,
            account: investment.account,
            category: category
        )
        context.insert(transaction)
        linkedTransaction = transaction
        investment.account?.applyTransaction(amount: actualAmount, type: .expense)
        MoneyEventSync.sync(contributedInvestmentOccurrence: self, context: context)
    }
}
