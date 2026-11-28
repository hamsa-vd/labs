import SwiftUI

struct CalculationInfoButton: View {
    let title: String
    let steps: [CalculationStep]
    var showsWeatherAttribution = false

    @State private var showing = false

    var body: some View {
        // The existing row supplies the height. Reserve only horizontal space in its layout.
        Color.clear
            .frame(width: 44, height: 1)
            .overlay {
                Button {
                    showing = true
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.body)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.primary)
                .accessibilityLabel("How is this worked out?")
            }
            .sheet(isPresented: $showing) {
                NavigationStack {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(steps.indices, id: \.self) { index in
                                let step = steps[index]
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(step.title).font(.subheadline.weight(.semibold))
                                    Text(step.value).font(.body)
                                }
                                .accessibilityElement(children: .combine)
                            }
                            if showsWeatherAttribution {
                                WeatherAttributionView()
                            }
                            Text("A general guide, not medical advice.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showing = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
    }
}
