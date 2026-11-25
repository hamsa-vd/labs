import SwiftUI

/// The dark bar with one action: "Added 250 ml · Undo", "A new Gulp is out · Update".
struct ToastBar: View {
    static let height: CGFloat = 56

    let text: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack {
            Text(text)
                .font(.text(15, .semibold))
            Spacer()
            Button(actionTitle, action: action)
                .font(.text(15, .bold))
                .foregroundStyle(Theme.toastLink)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
        }
        .padding(.leading, 18).padding(.trailing, 10)
        .frame(height: Self.height)
        .background(Theme.toastBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .foregroundStyle(Theme.toastInk)
    }
}
