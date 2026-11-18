import SwiftUI

/// "How much did you drink?" — opened from a reminder tap, the + button, or to edit an entry.
struct LogSheet: View {
    @Environment(WaterStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var suggestedML: Int
    var fromReminder = false
    var editing: DrinkEntry?

    @State private var amount: Double = 250
    @State private var time = Date.now

    private let presets = [150, 250, 330, 500, 750, 1000]

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                if fromReminder {
                    Text("Your droplet suggested **\(Volume.format(suggestedML))**. How much did you actually have?")
                        .multilineTextAlignment(.center)
                        .font(.callout)
                        .foregroundStyle(Theme.ink.opacity(0.75))
                        .padding(.horizontal)
                }

                GlassIllustration(fraction: amount / 1000, animated: true)
                    .frame(height: 170)
                    .animation(.spring(response: 0.5, dampingFraction: 0.7), value: amount)

                Text(Volume.format(Int(amount)))
                    .font(.system(size: 44, weight: .heavy, design: .rounded))
                    .contentTransition(.numericText(value: amount))
                    .animation(.snappy, value: amount)
                    .foregroundStyle(Theme.ink)

                Slider(value: $amount, in: 50...1500, step: 50) {
                    Text("Amount")
                } minimumValueLabel: {
                    Image(systemName: "drop").foregroundStyle(Theme.waterTop)
                } maximumValueLabel: {
                    Image(systemName: "drop.fill").foregroundStyle(Theme.waterBottom)
                }
                .padding(.horizontal)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(presets, id: \.self) { ml in
                        Button { amount = Double(ml) } label: {
                            Text(Volume.format(ml))
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Int(amount) == ml ? AnyShapeStyle(Theme.water) : AnyShapeStyle(Theme.card),
                                            in: Capsule())
                                .foregroundStyle(Int(amount) == ml ? .white : Theme.ink)
                        }
                        .buttonStyle(SquishStyle())
                    }
                }
                .padding(.horizontal)

                DatePicker("Time", selection: $time, in: ...Date.now, displayedComponents: [.hourAndMinute])
                    .padding(.horizontal)
                    .foregroundStyle(Theme.ink)

                Spacer(minLength: 0)

                Button(action: save) {
                    Text(editing == nil ? "Log \(Volume.format(Int(amount)))" : "Save")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Theme.water, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(SquishStyle())
                .padding(.horizontal)
            }
            .padding(.vertical)
            .background(Theme.sky.ignoresSafeArea())
            .navigationTitle(editing == nil ? "Log water" : "Edit drink")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .onAppear {
            amount = Double(editing?.amountML ?? suggestedML)
            time = editing?.date ?? .now
        }
    }

    private func save() {
        if var e = editing {
            e.amountML = Int(amount)
            e.date = time
            store.update(e)
        } else {
            store.log(Int(amount), source: fromReminder ? .reminder : .app, at: time)
        }
        dismiss()
    }
}
