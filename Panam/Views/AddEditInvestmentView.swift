//
//  AddEditInvestmentView.swift
//  Panam
//

import SwiftUI
import SwiftData

struct AddEditInvestmentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(EmailFetchCoordinator.self) private var emailCoordinator

    /// The investment being edited, or nil when creating a new one.
    var investment: Investment?
    var initialName: String?
    var initialAmount: Double?
    var initialCurrentValue: Double?
    var initialInstrumentType: InstrumentType?
    var initialHoldingName: String?
    var onSaved: ((Investment) -> Void)?

    @Query(sort: \Account.name) private var accounts: [Account]

    @State private var instrumentType: InstrumentType = .mutualFund
    @State private var name = ""
    @State private var amount: Double?
    @State private var date: Date = .now
    @State private var note = ""
    @State private var selectedAccount: Account?

    @State private var isRecurring = true
    @State private var cadence: Cadence = .monthly
    @State private var autopayEnabled = false
    @State private var priorAmount: Double = 0

    @State private var currentValue: Double?
    @State private var lastValuationDate: Date?
    @State private var upstoxHoldingName: String?
    @State private var showingEmailHoldingPicker = false
    @State private var isPaused = false
    @State private var pausedDate: Date? = nil

    private var isEditing: Bool { investment != nil }

    private var canSave: Bool {
        guard let amount, amount > 0 else { return false }
        return !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var investedAmountForReturns: Double? {
        if let investment {
            return investment.investedValue
        }
        if isRecurring {
            return priorAmount + (amount ?? 0)
        }
        return amount
    }

    private var bestEmailCandidate: DematHoldingReviewCandidate? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return emailCoordinator.dematReviewCandidates.first { candidate in
            if let holdingName = upstoxHoldingName, candidate.holding.instrumentName == holdingName {
                return true
            }
            return DematHoldingExtractor.namesAreSimilar(candidate.holding.instrumentName, trimmed)
        }
    }

    init(
        investment: Investment? = nil,
        initialName: String? = nil,
        initialAmount: Double? = nil,
        initialCurrentValue: Double? = nil,
        initialInstrumentType: InstrumentType? = nil,
        initialHoldingName: String? = nil,
        onSaved: ((Investment) -> Void)? = nil
    ) {
        self.investment = investment
        self.initialName = initialName
        self.initialAmount = initialAmount
        self.initialCurrentValue = initialCurrentValue
        self.initialInstrumentType = initialInstrumentType
        self.initialHoldingName = initialHoldingName
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Instrument", selection: $instrumentType) {
                        ForEach(InstrumentType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(type)
                        }
                    }

                    TextField("Name", text: $name)

                    TextField("Amount", value: $amount, format: .number)
                        .keyboardType(.decimalPad)
                }

                Section {
                    TextField("Current Holding Value", value: $currentValue, format: .number)
                        .keyboardType(.decimalPad)

                    if let currentValue, let invested = investedAmountForReturns, invested > 0 {
                        let diff = currentValue - invested
                        let pct = (diff / invested) * 100
                        LabeledContent("Estimated Return") {
                            HStack(spacing: 4) {
                                Text("\(diff >= 0 ? "+" : "−")\(abs(diff), format: .currency(code: "INR").locale(Locale(identifier: "en_IN")))")
                                Text("(\(pct >= 0 ? "+" : "−")\(abs(pct).formatted(.number.precision(.fractionLength(1))))%)")
                            }
                            .font(.caption)
                            .foregroundStyle(diff >= 0 ? .green : .red)
                        }
                    }

                    if let candidate = bestEmailCandidate, candidate.currentValue != currentValue {
                        Button {
                            applyCandidate(candidate)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("From Demat Email: \(candidate.holding.instrumentName)")
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                    if let val = candidate.currentValue {
                                        Text(val, format: .currency(code: "INR").locale(Locale(identifier: "en_IN")))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text("Use Value")
                                    .font(.caption.bold())
                                    .foregroundStyle(Color.appPrimary)
                            }
                        }
                    }

                    Button {
                        showingEmailHoldingPicker = true
                    } label: {
                        Label("Import from Email Statement", systemImage: "envelope.badge")
                    }
                } header: {
                    Text("Current Holding Value")
                } footer: {
                    if let lastValuationDate {
                        Text("Valuation as of \(lastValuationDate.formatted(date: .abbreviated, time: .omitted)). You can edit this value manually or import it from broker/demat statement emails.")
                    } else {
                        Text("Enter the current market value of this holding manually, or tap 'Import from Email Statement' to pull from broker/demat statement emails.")
                    }
                }

                Section {
                    Toggle("Recurring (SIP)", isOn: $isRecurring)
                        .disabled(isEditing)

                    if isRecurring {
                        Picker("Cadence", selection: $cadence) {
                            ForEach(Cadence.allCases, id: \.self) { cadence in
                                Text(cadence.displayName).tag(cadence)
                            }
                        }

                        Toggle("Autopay", isOn: $autopayEnabled)

                        TextField("Already Invested (before this)", value: $priorAmount, format: .number)
                            .keyboardType(.decimalPad)

                        if isEditing {
                            Toggle("Pause Investment", isOn: $isPaused)
                            if isPaused, let pausedDate {
                                Text("Paused since \(pausedDate.formatted(date: .abbreviated, time: .omitted)). Resume to schedule new occurrences.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    if isEditing {
                        Text("Recurring can't be toggled after creation.")
                    }
                }

                Section {
                    Picker("Account", selection: $selectedAccount) {
                        Text("None").tag(nil as Account?)
                        ForEach(accounts) { account in
                            Text(account.name).tag(account as Account?)
                        }
                    }

                    DatePicker("Date", selection: $date, displayedComponents: .date)

                    TextField("Note (optional)", text: $note)
                }
            }
            .navigationTitle(isEditing ? "Edit Investment" : "New Investment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.appPrimary)
                    .disabled(!canSave)
                }
            }
            .onAppear(perform: populateFromInvestment)
            .sheet(isPresented: $showingEmailHoldingPicker) {
                EmailHoldingPickerSheet(currentName: name) { candidate in
                    applyCandidate(candidate)
                }
            }
        }
    }

    private func applyCandidate(_ candidate: DematHoldingReviewCandidate) {
        if let val = candidate.currentValue {
            currentValue = val
            lastValuationDate = .now
        }
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            name = candidate.holding.instrumentName
        }
        if amount == nil || amount == 0 {
            amount = candidate.currentValue
        }
        upstoxHoldingName = candidate.holding.instrumentName
    }

    private func populateFromInvestment() {
        if let investment {
            instrumentType = investment.instrumentType
            name = investment.name
            amount = investment.amount
            date = investment.date
            note = investment.note
            selectedAccount = investment.account
            isRecurring = investment.isRecurring
            cadence = investment.cadence ?? .monthly
            autopayEnabled = investment.autopayEnabled
            priorAmount = investment.priorAmount
            currentValue = investment.currentValue
            lastValuationDate = investment.lastValuationDate
            upstoxHoldingName = investment.upstoxHoldingName
            isPaused = investment.isPaused
            pausedDate = investment.pausedDate
        } else {
            if let initialName { name = initialName }
            if let initialAmount { amount = initialAmount }
            if let initialCurrentValue { currentValue = initialCurrentValue }
            if let initialInstrumentType { instrumentType = initialInstrumentType }
            if let initialHoldingName { upstoxHoldingName = initialHoldingName }
            if initialCurrentValue != nil { lastValuationDate = .now }
        }
    }

    /// The preset category used for investment money movements.
    private func investmentCategory() -> Category? {
        let descriptor = FetchDescriptor<Category>(
            predicate: #Predicate { $0.name == "Investment" }
        )
        return try? modelContext.fetch(descriptor).first
    }

    private func save() {
        guard let amount, amount > 0 else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return }

        if let investment {
            let wasRecurring = investment.isRecurring
            let originalAmount = investment.amount
            let originalCadence = investment.cadence
            let originalDate = investment.date

            if !wasRecurring, let old = investment.linkedTransaction {
                // Simplest safe approach: reverse and drop the old linked
                // transaction, then create a fresh one below if needed.
                old.account?.reverseTransaction(amount: old.amount, type: old.type)
                modelContext.delete(old)
                investment.linkedTransaction = nil
            }

            investment.instrumentType = instrumentType
            investment.name = trimmedName
            investment.amount = amount
            investment.date = date
            investment.note = note
            investment.account = selectedAccount

            if investment.currentValue != currentValue || (currentValue != nil && investment.lastValuationDate != lastValuationDate) {
                investment.currentValue = currentValue
                investment.lastValuationDate = currentValue != nil ? (lastValuationDate ?? .now) : nil
            }
            if let upstoxHoldingName {
                investment.upstoxHoldingName = upstoxHoldingName
            }

            if wasRecurring {
                investment.autopayEnabled = autopayEnabled
                investment.cadence = cadence
                investment.priorAmount = priorAmount

                if investment.isPaused != isPaused {
                    InvestmentOccurrenceGenerator.setPaused(isPaused, for: investment, context: modelContext)
                } else if !isPaused {
                    if amount != originalAmount || cadence != originalCadence || date != originalDate {
                        InvestmentOccurrenceGenerator.regenerateFutureUncontributed(for: investment, context: modelContext)
                    }
                }
            } else {
                linkTransactionIfNeeded(to: investment, amount: amount, name: trimmedName)
            }
            onSaved?(investment)
        } else {
            let newInvestment = Investment(
                instrumentType: instrumentType,
                name: trimmedName,
                amount: amount,
                date: date,
                note: note,
                account: selectedAccount,
                isRecurring: isRecurring,
                cadence: isRecurring ? cadence : nil,
                isActive: true,
                autopayEnabled: isRecurring ? autopayEnabled : false,
                priorAmount: isRecurring ? priorAmount : 0
            )
            newInvestment.currentValue = currentValue
            if currentValue != nil {
                newInvestment.lastValuationDate = lastValuationDate ?? .now
            }
            newInvestment.upstoxHoldingName = upstoxHoldingName
            modelContext.insert(newInvestment)

            if isRecurring {
                InvestmentOccurrenceGenerator.generateOccurrences(for: newInvestment, context: modelContext)
            } else {
                linkTransactionIfNeeded(to: newInvestment, amount: amount, name: trimmedName)
            }
            onSaved?(newInvestment)
        }
        dismiss()
    }

    private func linkTransactionIfNeeded(to investment: Investment, amount: Double, name: String) {
        guard let selectedAccount else { return }
        let transaction = Transaction(
            amount: amount,
            date: date,
            note: name,
            type: .expense,
            account: selectedAccount,
            category: investmentCategory()
        )
        modelContext.insert(transaction)
        investment.linkedTransaction = transaction
        selectedAccount.applyTransaction(amount: amount, type: .expense)
    }
}

// MARK: - Email Holding Picker Sheet

private struct EmailHoldingPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EmailFetchCoordinator.self) private var coordinator

    @Query(sort: \Investment.name) private var investments: [Investment]

    @AppStorage(AppSettings.dematSenderTermsKey)
    private var dematSenderTermsRaw = AppSettings.dematSenderTermsDefault

    let currentName: String
    let onSelect: (DematHoldingReviewCandidate) -> Void

    @State private var showingDematStatementsManager = false

    private var dematSenderTerms: [String] {
        dematSenderTermsRaw
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var isFetching: Bool {
        coordinator.isFetching && coordinator.fetchType == .dematStatements
    }

    var body: some View {
        NavigationStack {
            List {
                if isFetching {
                    Section {
                        VStack(spacing: 8) {
                            ProgressView()
                            Text("Fetching demat statements from Gmail…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                }

                if !coordinator.dematReviewCandidates.isEmpty {
                    Section {
                        ForEach(coordinator.dematReviewCandidates) { candidate in
                            Button {
                                onSelect(candidate)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(candidate.holding.instrumentName)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                        if !currentName.isEmpty && DematHoldingExtractor.namesAreSimilar(candidate.holding.instrumentName, currentName) {
                                            Text("Suggested Match")
                                                .font(.caption2.bold())
                                                .foregroundStyle(Color.appPrimary)
                                        }
                                    }
                                    Spacer()
                                    if let val = candidate.currentValue {
                                        Text(val, format: .currency(code: "INR").locale(Locale(identifier: "en_IN")))
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Holdings Extracted from Email")
                    } footer: {
                        Text("Tap a holding to use its current valuation.")
                    }
                } else if !isFetching {
                    Section {
                        VStack(spacing: 8) {
                            Image(systemName: "envelope.badge")
                                .font(.largeTitle)
                                .foregroundStyle(.secondary)
                            Text("No Extracted Holdings Available")
                                .font(.headline)
                            Text("Fetch broker/demat statement emails (such as Upstox) from Gmail to import holding values.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                }

                Section {
                    Button {
                        coordinator.startDematFetch(senderTerms: dematSenderTerms, investments: investments)
                    } label: {
                        HStack {
                            Label("Fetch Demat Statements from Gmail", systemImage: "arrow.clockwise")
                            Spacer()
                            if isFetching {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isFetching || dematSenderTerms.isEmpty)

                    Button {
                        showingDematStatementsManager = true
                    } label: {
                        Label("Manage Senders & Statements", systemImage: "gearshape")
                    }
                } header: {
                    Text("Email Statement Options")
                } footer: {
                    if dematSenderTerms.isEmpty {
                        Text("No sender addresses configured. Tap 'Manage Senders & Statements' to add your broker's sender email.")
                    }
                }
            }
            .navigationTitle("Import from Email")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showingDematStatementsManager) {
                DematStatementsSheet()
            }
        }
    }
}

#Preview {
    AddEditInvestmentView()
        .environment(EmailFetchCoordinator())
        .modelContainer(
            for: [Account.self, Category.self, Transaction.self,
                  RecurringPayment.self, RecurringOccurrence.self,
                  Person.self, LendingEntry.self, Investment.self, InvestmentOccurrence.self],
            inMemory: true
        )
}
