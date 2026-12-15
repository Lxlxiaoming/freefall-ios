import SwiftUI

struct FeedRow: View {
    let item: FeedItem

    @ViewBuilder var body: some View {
        switch item.kind {
        case .user:
            HStack {
                Spacer(minLength: 50)
                Text(item.text)
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        case .assistant:
            HStack {
                Text(item.text)
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.95))
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.white.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                Spacer(minLength: 30)
            }
        case .guide:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "hand.point.up.left").font(.system(size: 10)).foregroundStyle(.yellow)
                Text(item.text).font(.system(size: 11, design: .monospaced)).foregroundStyle(.yellow.opacity(0.9))
                Spacer()
            }
            .padding(.horizontal, 4)
        case .system:
            Text(item.text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}
