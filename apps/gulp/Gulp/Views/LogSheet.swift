import SwiftUI

/// "Add water": opened from a reminder tap, the Other button, or to edit an entry.
struct LogSheet: View {
    @Environment(WaterStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var suggestedML: Int
    var fromReminder = false
    var editing: DrinkEntry?

    @State private var amount: Double = 250
    @State private var time = Date.now
    /// Text typed after tapping the amount. Only used while the field is focused.
    @State private var typed = ""
    @FocusState private var typing: Bool
    @State private var pickingTime = false

    private let presets = [150, 250, 330, 500, 750, 1000]
    private let step = 50.0
    private let range = 50.0...2000.0

    var body: some View {
        VStack(spacing: 0) {
            titleRow

            if fromReminder && !typing {
                Text("Gulp suggested **\(Volume.format(suggestedML))**. How much did you have?")
                    .font(.text(14))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }

            // Hidden while the keyboard is up, so the amount stays in view.
            if !typing {
                glassRow
                    .padding(.top, 10)
                    .transition(.opacity)
            }

            amountField.padding(.top, typing ? 24 : 14)

            if !typing {
                presetGrid.padding(.top, 22)
                whenRow.padding(.top, 20)
            }

            Spacer(minLength: 16)

            Button(action: save) {
                Text(editing == nil ? "Add \(Volume.format(Int(amount)))" : "Save")
                    .font(.display(20, .black))
                    .contentTransition(.numericText(value: amount))
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .foregroundStyle(Theme.primaryInk)
                    .background(Theme.primary, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Theme.primaryShadow, radius: 12, y: 10)
            }
            .buttonStyle(SquishStyle())
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .foregroundStyle(Theme.ink)
        .animation(.snappy, value: typing)
        .animation(.snappy, value: amount)
        .sensoryFeedback(.selection, trigger: amount)
        .presentationDetents([.height(640)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground(Theme.bg)
        .onAppear {
            amount = Double(editing?.amountML ?? suggestedML)
            time = editing?.date ?? .now
        }
    }

    // MARK: Parts

    private var titleRow: some View {
        ZStack {
            Text(editing == nil ? "Add water" : "Edit drink")
                .font(.text(17, .semibold))
            HStack {
                Button("Cancel") { dismiss() }
                    .font(.text(16, .medium))
                Spacer()
                if typing {
                    Button("Done") { typing = false }
                        .font(.text(16, .semibold))
                }
            }
            .foregroundStyle(Theme.primary)
        }
        .frame(height: 44)
    }

    private var glassRow: some View {
        HStack(spacing: 22) {
            stepButton("minus", label: "Less, 50 ml") { amount = max(range.lowerBound, amount - step) }
            TaperedGlass(fraction: min(amount / 1000, 1))
                .frame(width: 110, height: 138)
                .animation(.spring(response: 0.5, dampingFraction: 0.75), value: amount)
                .accessibilityElement()
                .accessibilityLabel("Glass, \(Volume.format(Int(amount)))")
            stepButton("plus", label: "More, 50 ml") { amount = min(range.upperBound, amount + step) }
        }
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            typing = false
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .bold))
                .frame(width: 52, height: 52)
                .background(Theme.surface, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(SquishStyle())
        .accessibilityLabel(label)
    }

    /// The big amount. Tap it to type an exact number of millilitres.
    private var amountField: some View {
        VStack(spacing: 6) {
            ZStack {
                // Hidden field that owns the keyboard; the visible text below mirrors it.
                TextField("", text: $typed)
                    .keyboardType(.numberPad)
                    .focused($typing)
                    .opacity(0.01)
                    .frame(width: 1, height: 1)
                    .accessibilityHidden(true)
                    .onChange(of: typed) {
                        let digits = String(typed.filter(\.isNumber).prefix(4))
                        if digits != typed { typed = digits }
                        if let ml = Int(digits), ml > 0 { amount = Double(min(ml, 5000)) }
                    }

                Button {
                    typed = ""
                    typing = true
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(typing && typed.isEmpty ? "0 ml" : Volume.format(Int(amount)))
                            .font(.display(52, .black))
                            .tracking(-1)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: amount))
                        Image(systemName: typing ? "keyboard.chevron.compact.down" : "pencil")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 2)
                    .background(typing ? AnyShapeStyle(Theme.surface) : AnyShapeStyle(.clear),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Amount, \(Volume.format(Int(amount)))")
                .accessibilityHint("Double-tap to type an amount in millilitres")
            }
            Text(typing ? "Type the amount in ml" : afterText)
                .font(.text(14))
                .foregroundStyle(Theme.muted)
                .contentTransition(.opacity)
        }
    }

    /// What this drink does to today's total.
    private var afterText: String {
        let others = store.todayTotal - (editing.map { Calendar.current.isDateInToday($0.date) ? $0.amountML : 0 } ?? 0)
        let left = store.dailyGoalML - others - Int(amount)
        if left > 0 { return "Leaves \(Volume.format(left)) to go today" }
        if left == 0 { return "That gets you to today’s goal" }
        return "That takes you past today’s goal"
    }

    private var presetGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(presets, id: \.self) { ml in
                let on = Int(amount) == ml
                Button { typing = false; amount = Double(ml) } label: {
                    Text(Volume.format(ml))
                        .font(.display(17, .heavy))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .foregroundStyle(on ? Theme.primaryInk : Theme.ink)
                        .background(on ? Theme.primary : Theme.surface,
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(SquishStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Common amounts")
    }

    private var whenRow: some View {
        HStack {
            Text("When").font(.text(15, .medium))
            Spacer()
            Button {
                typing = false
                pickingTime = true
            } label: {
                Text(timeLabel)
                    .font(.text(15, .semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(SquishStyle())
            .accessibilityLabel("Time, \(timeLabel)")
            .accessibilityHint("Double-tap to change when you drank it")
            .popover(isPresented: $pickingTime, arrowEdge: .bottom) {
                DatePicker("When", selection: $time, in: ...Date.now, displayedComponents: [.hourAndMinute])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(width: 260)
                    .padding(8)
                    .presentationCompactAdaptation(.popover)
                    .presentationBackground(Theme.surface)
            }
        }
        .padding(.leading, 16)
        .padding([.vertical, .trailing], 6)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var timeLabel: String {
        let clock = time.formatted(.dateTime.hour().minute())
        return abs(time.timeIntervalSinceNow) < 60 ? "Now, \(clock)" : clock
    }

    private func save() {
        typing = false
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

/// The sheet's tapered glass, with water that fills to `fraction` and gently sways.
private struct TaperedGlass: View, Animatable {
    var fraction: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Canvas { gc, size in
                // Artwork is 120×150 units.
                gc.scaleBy(x: size.width / 120, y: size.height / 150)
                let glass = Self.glass
                gc.fill(glass, with: .color(Theme.surface))

                var water = Path()
                let level = 142 - 134 * fraction
                let phase = reduceMotion ? 0 : t * 1.6
                water.move(to: CGPoint(x: 0, y: level))
                for x in stride(from: 0.0, through: 120, by: 4) {
                    water.addLine(to: CGPoint(x: x, y: level + sin(x / 60 * 2 * .pi + phase) * 2.5))
                }
                water.addLine(to: CGPoint(x: 120, y: 150))
                water.addLine(to: CGPoint(x: 0, y: 150))
                water.closeSubpath()
                if fraction > 0 {
                    gc.drawLayer { layer in
                        layer.clip(to: glass)
                        layer.fill(water, with: .linearGradient(Gradient(colors: [Theme.waterTop, Theme.waterBottom]),
                                                                startPoint: CGPoint(x: 0, y: level),
                                                                endPoint: CGPoint(x: 0, y: 150)))
                    }
                }

                gc.stroke(glass, with: .color(Theme.whaleStroke),
                          style: StrokeStyle(lineWidth: 4, lineJoin: .round))
                gc.fill(Path(roundedRect: CGRect(x: 26, y: 22, width: 7, height: 60), cornerRadius: 3.5),
                        with: .color(.white.opacity(colorScheme == .dark ? 0.18 : 0.7)))
            }
        }
    }

    private static let glass: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 10, y: 8))
        p.addLine(to: CGPoint(x: 110, y: 8))
        p.addLine(to: CGPoint(x: 100, y: 142))
        p.addLine(to: CGPoint(x: 20, y: 142))
        p.closeSubpath()
        return p
    }()
}
