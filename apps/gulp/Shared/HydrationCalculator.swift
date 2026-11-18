import Foundation

/// Estimates daily water needs from body measurements and lifestyle.
///
/// Uses the common 33 ml/kg guideline. For people with a BMI above 30 it applies
/// the weight to an "adjusted body weight" (ideal weight + 40% of the excess),
/// because fat tissue holds far less water than lean tissue — this is where
/// height matters. Activity, climate, age and pregnancy then nudge the result.
enum HydrationCalculator {
    static func dailyGoalML(for p: UserProfile) -> Int {
        let heightM = max(p.heightCm, 100) / 100
        let bmi = p.weightKg / (heightM * heightM)

        var weight = p.weightKg
        if bmi > 30 {
            let ideal = idealWeightKg(heightCm: p.heightCm, sex: p.sex)
            weight = ideal + 0.4 * (p.weightKg - ideal)
        }

        var ml = weight * (p.age >= 65 ? 30 : 33)
        ml += p.activity.extraML
        ml += p.climate.extraML
        if p.isPregnantOrNursing { ml += 500 }

        let clamped = min(max(ml, 1500), 5000)
        return Int((clamped / 50).rounded() * 50)
    }

    static func bmi(for p: UserProfile) -> Double {
        let m = max(p.heightCm, 100) / 100
        return p.weightKg / (m * m)
    }

    /// Devine formula.
    private static func idealWeightKg(heightCm: Double, sex: BiologicalSex) -> Double {
        let inchesOver5ft = max(heightCm / 2.54 - 60, 0)
        switch sex {
        case .male: return 50 + 2.3 * inchesOver5ft
        case .female: return 45.5 + 2.3 * inchesOver5ft
        case .other: return 47.75 + 2.3 * inchesOver5ft
        }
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
