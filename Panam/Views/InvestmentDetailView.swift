//
//  InvestmentDetailView.swift
//  Panam
//

import SwiftUI
import SwiftData

/// Detail for any Investment, lumpsum or recurring (SIP-style) alike —
/// InvestmentsView routes both here now. Recurring-only content (cadence,
/// "Next" due date, contributed-so-far, the Occurrences list) only shows
/// when investment.isRecurring; a lumpsum investment shows just its basic
/// info (instrument, amount, date) plus Returns below, once any Demat
/// Statements match has been confirmed for it. Either way, Edit (toolbar)
/// is still how amount/date/account get changed — this view itself never
/// mutates those.
struct InvestmentDetailView: View {
    let investment: Investment

    @Environment(\.modelContext) private var modelContext

    @State private var showingEditSheet = false
    @State private var selectedOccurrence: InvestmentOccurrence?
    @State private var showingAllOccurrences = false

    private static let currencyFormat = FloatingPointFormatStyle<Double>.Currency
        .currency(code: "INR")
        .locale(Locale(identifier: "en_IN"))

    private var sortedOccurrences: [InvestmentOccurrence] {
        investment.occurrences.sorted { $0.dueDate < $1.dueDate }
    }

    /// Determines if an occurrence should be hidden from the default list view:
    /// 1. More than 3 days beyond the current date.
    /// 2. Marked as paid (contributed), paused, or bounced more than 3 days ago.
    /// Pending/due/overdue occurrences up to 3 days beyond current date are always shown.
    private func shouldHide(_ occurrence: InvestmentOccurrence) -> Bool {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: .now)

        // Don't show more than 3 days beyond the current date
        if let threeDaysAhead = calendar.date(byAdding: .day, value: 3, to: todayStart),
           calendar.startOfDay(for: occurrence.dueDate) > threeDaysAhead {
            return true
        }

        // Hide occurrences marked as paid, paused, or bounced more than 3 days ago
        if occurrence.isContributed || occurrence.isPaused || occurrence.isBounced {
            if let threeDaysAgo = calendar.date(byAdding: .day, value: -3, to: todayStart),
               calendar.startOfDay(for: occurrence.dueDate) < threeDaysAgo {
                return true
            }
        }

        return false
    }

    private var visibleOccurrences: [InvestmentOccurrence] {
        if showingAllOccurrences {
            return sortedOccurrences
        }
        return sortedOccurrences.filter { !shouldHide($0) }
    }

    private var hiddenOccurrencesCount: Int {
        sortedOccurrences.count - visibleOccurrences.count
    }

    private var nextDueDate: Date? {
        investment.occurrences
            .filter { !$0.isContributed && !$0.isBounced && !$0.isPaused }
            .min(by: { $0.dueDate < $1.dueDate })?
            .dueDate
    }

    /// "Money in" vs. "what it's worth now" — nil (section hidden entirely)
    /// until a Demat Statements match has actually been confirmed at least
    /// once (Investment.currentValue's doc comment).
    private var returnsAmount: Double? {
        guard let currentValue = investment.currentValue else { return nil }
        return currentValue - investment.investedValue
    }

    private var returnsPercent: Double? {
        guard let returnsAmount, investment.investedValue != 0 else { return nil }
        return (returnsAmount / investment.investedValue) * 100
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Instrument", value: investment.instrumentType.displayName)

                if investment.isRecurring {
                    if let cadence = investment.cadence {
                        LabeledContent("Cadence", value: cadence.displayName)
                    }
                    if let nextDueDate {
                        LabeledContent("Next") {
                            Text(nextDueDate, format: .dateTime.day().month(.abbreviated).year())
                        }
                    }
                    if investment.autopayEnabled {
                        HStack {
                            Text("Autopay")
                            Spacer()
                            Image(systemName: "a.circle.fill")
                                .foregroundStyle(.tint)
                        }
                    }
                } else {
                    // Lumpsum has no due-date/cadence concept — just when
                    // the money actually moved.
                    LabeledContent("Date") {
                        Text(investment.date, format: .dateTime.day().month(.abbreviated).year())
                    }
                }

                LabeledContent(investment.isRecurring ? "Amount per Installment" : "Amount") {
                    Text(investment.amount, format: Self.currencyFormat)
                }

                if investment.isRecurring {
                    if investment.priorAmount > 0 {
                        LabeledContent("Starting Amount") {
                            Text(investment.priorAmount, format: Self.currencyFormat)
                        }
                    }
                    LabeledContent("Total Contributed") {
                        Text(investment.totalContributed, format: Self.currencyFormat)
                    }
                    if investment.isPaused {
                        HStack {
                            Text("Status")
                            Spacer()
                            Text("Paused\(investment.pausedDate != nil ? " since \(investment.pausedDate!.formatted(date: .abbreviated, time: .omitted))" : "")")
                                .foregroundStyle(.purple)
                        }
                    } else if !investment.isActive {
                        HStack {
                            Text("Status")
                            Spacer()
                            Text("Inactive")
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }

            if investment.isRecurring {
                Section {
                    Button {
                        togglePauseInvestment()
                    } label: {
                        HStack {
                            Label(investment.isPaused ? "Resume Recurring Investment" : "Pause Recurring Investment",
                                  systemImage: investment.isPaused ? "play.circle.fill" : "pause.circle.fill")
                            Spacer()
                        }
                    }
                    .tint(investment.isPaused ? .blue : .purple)
                } footer: {
                    if investment.isPaused {
                        Text("This investment is paused. Resuming will schedule future occurrences starting today.")
                    } else {
                        Text("Pausing temporarily stops upcoming occurrences without deleting past contributions.")
                    }
                }
            }

            // Clearly separate from the Section above — Invested there is
            // pure contribution history and never moves on its own;
            // everything here is the current-worth figure a confirmed Demat
            // Statements match writes (see Investment.currentValue).
            if investment.currentValue == nil {
                Section {
                    Button {
                        showingEditSheet = true
                    } label: {
                        HStack {
                            Label("Add Current Holding Value", systemImage: "plus.circle")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                } footer: {
                    Text("Track returns by adding the current value of this holding manually or importing it from email statements.")
                }
            }

            if let currentValue = investment.currentValue, let returnsAmount {
                Section {
                    LabeledContent("Current Value") {
                        Text(currentValue, format: Self.currencyFormat)
                    }
                    LabeledContent("Returns") {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(returnsAmount >= 0 ? "+" : "−")\(abs(returnsAmount), format: Self.currencyFormat)")
                                .foregroundStyle(returnsAmount >= 0 ? .green : .red)
                            if let returnsPercent {
                                Text("\(returnsPercent >= 0 ? "+" : "−")\(abs(returnsPercent).formatted(.number.precision(.fractionLength(1))))%")
                                    .font(.caption)
                                    .foregroundStyle(returnsAmount >= 0 ? .green : .red)
                            }
                        }
                    }
                    if let lastValuationDate = investment.lastValuationDate {
                        LabeledContent("As Of") {
                            Text(lastValuationDate, format: .dateTime.day().month(.abbreviated).year())
                        }
                    }
                } header: {
                    Text("Returns")
                } footer: {
                    Text("What this investment is actually worth right now — separate from Invested above, which is only what you've put in.")
                }
            }

            if investment.isRecurring {
                Section {
                    ForEach(visibleOccurrences) { occurrence in
                        Button {
                            selectedOccurrence = occurrence
                        } label: {
                            OccurrenceRow(occurrence: occurrence)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            occurrenceActions(for: occurrence)
                        }
                        .contextMenu {
                            occurrenceActions(for: occurrence)
                        }
                    }

                    if hiddenOccurrencesCount > 0 {
                        Button {
                            withAnimation {
                                showingAllOccurrences.toggle()
                            }
                        } label: {
                            HStack {
                                Text(showingAllOccurrences ? "Show fewer occurrences" : "Show all occurrences (\(hiddenOccurrencesCount) hidden)")
                                    .font(.subheadline)
                                    .foregroundStyle(Color.appPrimary)
                                Spacer()
                                Image(systemName: showingAllOccurrences ? "chevron.up" : "chevron.down")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Occurrences")
                } footer: {
                    if hiddenOccurrencesCount > 0 && !showingAllOccurrences {
                        Text("Occurrences beyond 3 days from today or marked paid, paused, or bounced more than 3 days ago are hidden.")
                    }
                }
            }
        }
        .navigationTitle(investment.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") {
                    showingEditSheet = true
                }
            }
        }
        .sheet(isPresented: $showingEditSheet) {
            AddEditInvestmentView(investment: investment)
        }
        .sheet(item: $selectedOccurrence) { occurrence in
            if occurrence.isContributed {
                PaymentSummaryView(
                    title: "Contribution Details",
                    dueDate: occurrence.dueDate,
                    expectedAmount: occurrence.expectedAmount,
                    actualAmount: occurrence.actualAmount,
                    completedDate: occurrence.contributedDate,
                    amountLabel: "Contributed",
                    dateLabel: "Contributed On",
                    onMarkUnpaid: { markUnpaid(occurrence) }
                )
                .presentationDetents([.medium])
            } else if occurrence.isBounced {
                PaymentSummaryView(
                    title: "Contribution Details",
                    dueDate: occurrence.dueDate,
                    expectedAmount: occurrence.expectedAmount,
                    actualAmount: 0,
                    completedDate: occurrence.bouncedDate,
                    amountLabel: "Contributed",
                    dateLabel: "Bounced On",
                    statusLabel: "Bounced",
                    actionButtonTitle: "Mark as Not Bounced",
                    onMarkUnpaid: {
                        occurrence.isBounced = false
                        occurrence.bouncedDate = nil
                    }
                )
                .presentationDetents([.medium])
            } else if occurrence.isPaused {
                PaymentSummaryView(
                    title: "Contribution Details",
                    dueDate: occurrence.dueDate,
                    expectedAmount: occurrence.expectedAmount,
                    actualAmount: 0,
                    completedDate: occurrence.pausedDate,
                    amountLabel: "Contributed",
                    dateLabel: "Paused On",
                    statusLabel: "Paused",
                    actionButtonTitle: "Mark as Not Paused",
                    onMarkUnpaid: {
                        occurrence.isPaused = false
                        occurrence.pausedDate = nil
                    }
                )
                .presentationDetents([.medium])
            } else {
                PaymentConfirmationSheet(
                    title: "Mark as Contributed",
                    dueDate: occurrence.dueDate,
                    expectedAmount: occurrence.expectedAmount
                ) { actual in
                    occurrence.isBounced = false
                    occurrence.bouncedDate = nil
                    occurrence.isPaused = false
                    occurrence.pausedDate = nil
                    occurrence.markContributed(actualAmount: actual, context: modelContext)
                }
                .presentationDetents([.medium])
            }
        }
        .onAppear {
            if investment.cadence == .daily {
                for occurrence in investment.occurrences where occurrence.isContributed {
                    if occurrence.contributedDate != occurrence.dueDate {
                        occurrence.contributedDate = occurrence.dueDate
                    }
                    if let tx = occurrence.linkedTransaction, tx.date != occurrence.dueDate {
                        tx.date = occurrence.dueDate
                    }
                }
            }
        }
    }

    private func togglePauseInvestment() {
        InvestmentOccurrenceGenerator.setPaused(!investment.isPaused, for: investment, context: modelContext)
    }

    @ViewBuilder
    private func occurrenceActions(for occurrence: InvestmentOccurrence) -> some View {
        if !occurrence.isContributed && !occurrence.isBounced && !occurrence.isPaused {
            Button {
                occurrence.isBounced = true
                occurrence.bouncedDate = .now
            } label: {
                Label("Mark as Bounced", systemImage: "xmark.circle")
            }
            .tint(.orange)

            Button {
                occurrence.isPaused = true
                occurrence.pausedDate = .now
            } label: {
                Label("Mark as Paused", systemImage: "pause.circle")
            }
            .tint(.purple)
        } else if occurrence.isBounced {
            Button {
                occurrence.isBounced = false
                occurrence.bouncedDate = nil
            } label: {
                Label("Mark as Not Bounced", systemImage: "arrow.uturn.backward")
            }
            .tint(.blue)
        } else if occurrence.isPaused {
            Button {
                occurrence.isPaused = false
                occurrence.pausedDate = nil
            } label: {
                Label("Mark as Not Paused", systemImage: "arrow.uturn.backward")
            }
            .tint(.blue)
        }
        if occurrence.isContributed {
            Button(role: .destructive) {
                markUnpaid(occurrence)
            } label: {
                Label("Mark as Unpaid", systemImage: "arrow.uturn.backward")
            }
        }
    }

    private func markUnpaid(_ occurrence: InvestmentOccurrence) {
        if let transaction = occurrence.linkedTransaction {
            transaction.account?.reverseTransaction(amount: transaction.amount, type: transaction.type)
            modelContext.delete(transaction)
            occurrence.linkedTransaction = nil
        }
        occurrence.isContributed = false
        occurrence.actualAmount = nil
        occurrence.contributedDate = nil
        occurrence.isBounced = false
        occurrence.bouncedDate = nil
        occurrence.isPaused = false
        occurrence.pausedDate = nil
    }
}

private struct OccurrenceRow: View {
    let occurrence: InvestmentOccurrence

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(occurrence.dueDate, format: .dateTime.day().month(.abbreviated).year())
                Text(occurrence.expectedAmount,
                     format: .currency(code: "INR").locale(Locale(identifier: "en_IN")))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if occurrence.isContributed {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    if let actualAmount = occurrence.actualAmount {
                        Text(actualAmount,
                             format: .currency(code: "INR").locale(Locale(identifier: "en_IN")))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
            } else if occurrence.isBounced {
                HStack(spacing: 6) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.orange)
                    Text("Bounced")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            } else if occurrence.isPaused {
                HStack(spacing: 6) {
                    Image(systemName: "pause.circle.fill")
                        .foregroundStyle(.purple)
                    Text("Paused")
                        .font(.subheadline)
                        .foregroundStyle(.purple)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            } else {
                HStack(spacing: 4) {
                    Text("Due")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

#Preview {
    NavigationStack {
        InvestmentDetailView(
            investment: Investment(instrumentType: .mutualFund, name: "Preview Index Fund",
                                   amount: 5000)
        )
    }
    .environment(EmailFetchCoordinator())
    .modelContainer(
        for: [Account.self, Category.self, Transaction.self,
              Investment.self, InvestmentOccurrence.self],
        inMemory: true
    )
}
