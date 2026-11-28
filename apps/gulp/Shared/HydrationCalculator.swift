import Foundation

struct CalculationStep {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }
}

/// Estimates daily water needs from body measurements and lifestyle.
///
/// Uses the common 33 ml/kg guideline. For people with a BMI above 30 it applies
/// the weight to an "adjusted body weight" (ideal weight + 40% of the excess),
/// because fat tissue holds far less water than lean tissue — this is where
/// height matters. Activity, climate, age and pregnancy then nudge the result.
enum HydrationCalculator {
    static let defaultGoalML = 2500

    static func dailyGoalML(for p: UserProfile) -> Int {
        dailyGoalML(for: p, record: nil)
    }

    static func explainGoal(for p: UserProfile, manualGoalML: Int? = nil) -> [CalculationStep] {
        var steps = manualGoalML.map { [manualGoalStep($0)] } ?? []
        let goal = dailyGoalML(for: p) { steps.append($0) }
        steps.append(.init("Gulp suggests", "\(Volume.format(goal)) a day"))
        return steps
    }

    static func manualGoalStep(_ ml: Int) -> CalculationStep {
        .init("Your own goal", "You set \(Volume.format(ml)) a day.")
    }

    private static func dailyGoalML(for p: UserProfile, record: ((CalculationStep) -> Void)?) -> Int {
        let bmi = bmi(for: p)
        var weight = p.weightKg
        if bmi > 30 {
            let inchesOver5ft = max(p.heightCm / 2.54 - 60, 0)
            let startingKg: Double
            switch p.sex {
            case .male: startingKg = 50
            case .female: startingKg = 45.5
            case .other: startingKg = 47.75
            }
            let ideal = startingKg + 2.3 * inchesOver5ft
            let excess = p.weightKg - ideal
            weight = ideal + 0.4 * excess
            record?(.init("BMI", "Yours is about \(number(bmi)), above 30, so Gulp adjusts the weight it uses."))
            record?(.init("Devine ideal weight", "At \(number(p.heightCm)) cm, Gulp uses \(number(startingKg)) kg + 2.3 kg × \(number(inchesOver5ft)) inches above 5 feet = \(number(ideal)) kg."))
            record?(.init("Adjusted weight", "\(number(ideal)) kg + 40% of the \(number(excess)) kg difference from your \(number(p.weightKg)) kg = \(number(weight)) kg"))
        }

        let rate = p.age >= 65 ? 30 : 33
        var ml = weight * Double(rate)
        if p.age >= 65 {
            record?(.init("Age", "At \(p.age), Gulp uses \(rate) ml per kg."))
        }
        record?(.init("Starting amount", "\(number(weight)) kg × \(rate) ml = \(number(ml)) ml"))
        ml += p.activity.extraML
        if p.activity.extraML > 0 {
            record?(.init("Activity", "\(p.activity.label) adds \(number(p.activity.extraML)) ml."))
        }
        ml += p.climate.extraML
        if p.climate.extraML != 0 {
            let change = p.climate.extraML > 0 ? "adds" : "takes off"
            record?(.init("Climate", "\(p.climate.label) \(change) \(number(abs(p.climate.extraML))) ml."))
        }
        if p.isPregnantOrNursing {
            let extra = 500
            ml += Double(extra)
            record?(.init("Pregnancy or breastfeeding", "Adds \(extra) ml."))
        }

        let clamped = min(max(ml, 1500), 5000)
        if clamped != ml {
            let bound = clamped > ml ? "minimum" : "maximum"
            record?(.init("Goal range", "Gulp brings \(number(ml)) ml to its \(Volume.format(Int(clamped))) \(bound)."))
        }
        let rounded = roundedTo50(clamped)
        if Double(rounded) != clamped {
            record?(.init("Rounding", "\(number(clamped)) ml rounds to \(Volume.format(rounded)), the nearest 50 ml."))
        }
        return rounded
    }

    /// The top of a healthy day's range. The goal is what you need; a fair bit more is fine,
    /// but past about 1.5× it the extra just goes straight through and, in large amounts,
    /// strains the kidneys. Never more than 6 L, unless the goal itself is close to that.
    static func upperLimitML(forGoal goal: Int) -> Int {
        let (scaled, cap) = limitInputs(forGoal: goal)
        return roundedTo50(min(scaled, cap))
    }

    static func manualLimitML(_ manual: Int, forGoal goal: Int, baseGoal: Int) -> Int {
        max(manual + max(goal - baseGoal, 0), goal + 250)
    }

    static func explainLimit(forGoal goal: Int, manual: Int?) -> [CalculationStep] {
        let (scaled, cap) = limitInputs(forGoal: goal)
        let suggested = upperLimitML(forGoal: goal)
        var steps: [CalculationStep] = []
        if let manual {
            let limit = manualLimitML(manual, forGoal: goal, baseGoal: goal)
            steps.append(.init("Your own max", "You set \(Volume.format(manual)) a day."))
            if limit != manual {
                steps.append(.init("Max a day", "Gulp keeps your max at least 250 ml above your \(Volume.format(goal)) goal, so it uses \(Volume.format(limit))."))
            }
        }
        steps.append(.init("Goal × 1.5", "\(Volume.format(goal)) × 1.5 = \(number(scaled)) ml"))
        if scaled > cap {
            steps.append(.init("Daily cap", "Gulp uses the higher of 6 L or your goal plus 500 ml as a cap. For you that’s \(Volume.format(Int(cap)))."))
        }
        if Double(suggested) != min(scaled, cap) {
            steps.append(.init("Rounding", "\(number(min(scaled, cap))) ml rounds to \(Volume.format(suggested)), the nearest 50 ml."))
        }
        steps.append(.init("Gulp suggests as your max", "\(Volume.format(suggested)) a day"))
        return steps
    }

    private static func limitInputs(forGoal goal: Int) -> (scaled: Double, cap: Double) {
        (Double(goal) * 1.5, max(Double(goal) + 500, 6000))
    }

    static func roundedTo50(_ ml: Double) -> Int {
        Int((ml / 50).rounded() * 50)
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// Drunk more than the healthy range today.
    static func isOverLimit(total: Int, goal: Int) -> Bool {
        total > upperLimitML(forGoal: goal)
    }

    static func bmi(for p: UserProfile) -> Double {
        let m = max(p.heightCm, 100) / 100
        return p.weightKg / (m * m)
    }
}

enum Volume {
    static func format(_ ml: Int) -> String {
        guard abs(ml) >= 1000 else { return "\(ml) ml" }
        var s = String(format: "%.2f", Double(ml) / 1000)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return "\(s) L"
    }

    /// "0.0", "0.5", "1.25" — at least one decimal, at most two.
    static func liters(_ ml: Int) -> String {
        var s = String(format: "%.2f", Double(ml) / 1000)
        if s.hasSuffix("0") { s.removeLast() }
        return s
    }
}
