import SwiftUI

/// Something only a grown-up should do: deleting, sharing, settings, updates.
struct GatedAction: Identifiable {
    let id = UUID()
    let reason: String
    let action: () -> Void
}

extension View {
    /// Shows a small arithmetic question before running a gated action.
    func parentGate(_ request: Binding<GatedAction?>) -> some View {
        modifier(ParentGateModifier(request: request))
    }
}

private struct ParentGateModifier: ViewModifier {
    @Binding var request: GatedAction?
    @State private var approved: GatedAction?

    func body(content: Content) -> some View {
        content.sheet(
            item: $request,
            onDismiss: {
                // Run after the sheet is gone, so the action can present its own sheet.
                let action = approved
                approved = nil
                action?.action()
            },
            content: { request in
                ParentGateView(reason: request.reason) {
                    approved = request
                }
            }
        )
    }
}

struct ParentGateView: View {
    let reason: String
    let onPass: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var a = Int.random(in: 4...9)
    @State private var b = Int.random(in: 3...9)
    @State private var answer = ""
    @State private var attempts = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "lock.fill")
                .font(.system(size: 44))
                .foregroundStyle(Theme.accent)
            Text("Grown-ups only")
                .font(Theme.rounded(30, .heavy))
            Text(reason)
                .font(.title3)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text("What is \(a) × \(b)?")
                .font(Theme.rounded(34, .bold).monospacedDigit())
            TextField("Answer", text: $answer)
                .keyboardType(.numberPad)
                .font(Theme.rounded(34, .bold).monospacedDigit())
                .multilineTextAlignment(.center)
                .frame(width: 180)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                .focused($focused)
                .onSubmit(check)
            if attempts > 0 {
                Text("Not quite — try a new one.")
                    .foregroundStyle(.red)
            }
            HStack(spacing: 16) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Button("Continue", action: check)
                    .buttonStyle(.borderedProminent)
                    .disabled(answer.isEmpty)
            }
            .controlSize(.large)
        }
        .padding(36)
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }

    private func check() {
        if Int(answer.trimmingCharacters(in: .whitespaces)) == a * b {
            onPass()
            dismiss()
        } else {
            attempts += 1
            answer = ""
            a = Int.random(in: 4...9)
            b = Int.random(in: 3...9)
        }
    }
}
