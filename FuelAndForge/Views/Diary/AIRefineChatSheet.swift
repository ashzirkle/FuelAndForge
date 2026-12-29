import SwiftUI

struct AIRefineChatSheet: View {
    @Environment(\.dismiss) private var dismiss

    let optionalImage: PreparedImage?
    let mealSlot: MealSlot
    let onApplyAndLog: (FoodEstimationResponse) -> Void
    let onApplyOnly: (FoodEstimationResponse) -> Void

    struct ChatMessage: Identifiable {
        let id = UUID()
        let isUser: Bool
        let text: String
        let deltaSummary: String?
    }

    @State private var workingEstimate: FoodEstimationResponse
    @State private var messages: [ChatMessage] = []
    @State private var draftInput: String = ""
    @State private var isSending = false
    @State private var errorMessage: String?

    private let quickChips = [
        "No oil or butter",
        "Half portion",
        "Double protein",
        "Dressing on the side"
    ]

    init(
        initialEstimate: FoodEstimationResponse,
        optionalImage: PreparedImage?,
        mealSlot: MealSlot,
        onApplyAndLog: @escaping (FoodEstimationResponse) -> Void,
        onApplyOnly: @escaping (FoodEstimationResponse) -> Void
    ) {
        self.optionalImage = optionalImage
        self.mealSlot = mealSlot
        self.onApplyAndLog = onApplyAndLog
        self.onApplyOnly = onApplyOnly
        _workingEstimate = State(initialValue: initialEstimate)

        var initialMessages: [ChatMessage] = []
        let intro = initialEstimate.clarifyingHint
            ?? "Current best guess is \(initialEstimate.totalCalories) kcal. Tell me about oils, sauces, cooking methods, or portion sizes to dial it in."
        initialMessages.append(ChatMessage(isUser: false, text: intro, deltaSummary: nil))
        _messages = State(initialValue: initialMessages)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 1. Pinned Live Sticky Macro Card
                VStack(alignment: .leading, spacing: 6) {
                    Text(workingEstimate.mealName)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    HStack {
                        Text("\(workingEstimate.totalCalories) kcal")
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Spacer()
                        Text("\(Int(workingEstimate.totalProteinGrams.rounded()))P · \(Int(workingEstimate.totalCarbsGrams.rounded()))C · \(Int(workingEstimate.totalFatGrams.rounded()))F")
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground))

                Divider()

                // 2. Conversation Thread
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(messages) { msg in
                                HStack {
                                    if msg.isUser { Spacer(minLength: 40) }
                                    VStack(alignment: msg.isUser ? .trailing : .leading, spacing: 4) {
                                        Text(msg.text)
                                            .font(.subheadline)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 9)
                                            .background(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(msg.isUser ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                                            )
                                            .foregroundStyle(msg.isUser ? .white : .primary)

                                        if let delta = msg.deltaSummary {
                                            Text(delta)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                                .monospacedDigit()
                                        }
                                    }
                                    if !msg.isUser { Spacer(minLength: 40) }
                                }
                                .id(msg.id)
                            }

                            if isSending {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("Updating macros...")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.top, 4)
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let lastID = messages.last?.id {
                            withAnimation { proxy.scrollTo(lastID, anchor: .bottom) }
                        }
                    }
                }

                // 3. Quick-Refinement Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickChips, id: \.self) { chip in
                            Button(chip) {
                                Task { await sendMessage(chip) }
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color(.secondarySystemGroupedBackground)))
                            .disabled(isSending)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }

                // 4. Input Bar (Native Keyboard Dictation Supported)
                HStack(spacing: 8) {
                    TextField("Refine portion, oil, sauce...", text: $draftInput)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.send)
                        .onSubmit {
                            let text = draftInput
                            Task { await sendMessage(text) }
                        }

                    Button {
                        let text = draftInput
                        Task { await sendMessage(text) }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                    .disabled(draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
                .padding(.top, 4)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Refine in Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") {
                        onApplyOnly(workingEstimate)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Log Meal") {
                        onApplyAndLog(workingEstimate)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func sendMessage(_ rawText: String) async {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSending else { return }

        draftInput = ""
        errorMessage = nil
        messages.append(ChatMessage(isUser: true, text: trimmed, deltaSummary: nil))
        isSending = true
        defer { isSending = false }

        do {
            let priorTurns = messages.dropLast().map { RefinementTurn(role: $0.isUser ? "user" : "assistant", text: $0.text) }
            let refinement = try await GeminiClient.shared.refineMeal(
                currentEstimate: workingEstimate,
                priorTurns: priorTurns,
                userMessage: trimmed,
                optionalImage: nil // Stateless JSON refinement (zero photo re-upload)
            )
            let updated = refinement.asEstimation(priorHint: workingEstimate.clarifyingHint)
            withAnimation(.snappy) {
                workingEstimate = updated
            }
            let sign = refinement.deltaCalories >= 0 ? "+" : ""
            let deltaStr = "\(sign)\(refinement.deltaCalories) kcal · \(signed(refinement.deltaProteinGrams))P / \(signed(refinement.deltaCarbsGrams))C / \(signed(refinement.deltaFatGrams))F"
            messages.append(ChatMessage(isUser: false, text: refinement.assistantReply, deltaSummary: deltaStr))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func signed(_ v: Double) -> String {
        let rounded = Int(v.rounded())
        return rounded >= 0 ? "+\(rounded)" : "\(rounded)"
    }
}
