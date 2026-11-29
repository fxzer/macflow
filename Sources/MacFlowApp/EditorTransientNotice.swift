import SwiftUI

/// Ephemeral editor feedback. Ongoing failures retain their own save/preview
/// status entry; this card never holds the workspace until manually dismissed.
struct EditorTransientNotice: View {
    let problem: AppProblem
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var remaining: CGFloat = 1

    private var content: (title: String, detail: String) {
        (problem.title ?? appLocalized("操作未完成"), appLocalized(problem.message))
    }

    var body: some View {
        let text = content
        let lifetime = min(max(Double(text.detail.count) * 0.08, 5), 10)
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                EditorSymbol("info", size: 17)
                    .font(.appUI(size: 13, weight: .semibold))
                    .foregroundStyle(EditorTheme.primaryText.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(EditorTheme.chrome(0.06), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(text.title).font(.appUI(size: 13, weight: .semibold))
                        .foregroundStyle(EditorTheme.chrome(0.86))
                    Text(text.detail).font(.appUI(size: 12))
                        .foregroundStyle(EditorTheme.chrome(0.56))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: dismiss) {
                    EditorSymbol("xmark", size: 12.5).font(.appUI(size: 10, weight: .semibold))
                }
                .buttonStyle(.editorDismissIcon(size: 24))
                .help("关闭提示")
                .accessibilityLabel("关闭提示")
            }
            GeometryReader { geometry in
                Capsule().fill(EditorTheme.chrome(0.045))
                Capsule().fill(LinearGradient(colors: [EditorTheme.chrome(0.12), EditorTheme.chrome(0.32)],
                                              startPoint: .leading, endPoint: .trailing))
                    .frame(width: geometry.size.width * remaining)
            }
            .frame(height: 2)
            .padding(.leading, 41)
            .accessibilityHidden(true)
        }
        .padding(14)
        .frame(width: 352)
        .modifier(EditorFloatingSurface(cornerRadius: 16))
        .appControlFocusAppearance()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.title + "：" + text.detail)
        .task {
            remaining = 1
            await Task.yield()
            guard !Task.isCancelled else { return }
            if !reduceMotion { withAnimation(.linear(duration: lifetime)) { remaining = 0 } }
            do { try await Task.sleep(for: .seconds(lifetime)) }
            catch { return }
            guard !Task.isCancelled else { return }
            dismiss()
        }
    }
}
