import SwiftUI
import WebKit

/// A single scrolling reading surface. Only the local renderer is navigable.
/// Model output is a string argument, never executable JavaScript or a URL.
final class AnswerBrowser: WKWebView, WKNavigationDelegate {
    private let formula: Bool
    private let compact: Bool
    private let onRender: ([String]) -> Void
    private let source: String
    private let fontSize: CGFloat
    private let onFailure: () -> Void
    private let entry = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Answer")
    private(set) var rendered = false

    init(source: String, fontSize: CGFloat, formula: Bool = false, compact: Bool = false,
         onRender: @escaping ([String]) -> Void = { _ in }, onFailure: @escaping () -> Void) {
        self.formula = formula
        self.compact = compact
        self.onRender = onRender
        self.source = source
        self.fontSize = fontSize
        self.onFailure = onFailure
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        super.init(frame: .zero, configuration: config)
        navigationDelegate = self
        allowsLinkPreview = false
        guard let entry else {
            Task { onFailure() }
            return
        }
        loadFileURL(entry, allowingReadAccessTo: entry.deletingLastPathComponent())
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let entry, action.request.url == entry, action.targetFrame?.isMainFrame == true else { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task {
            do {
                let result = try await callAsyncJavaScript("return renderAnswer(source, size, formula, compact)",
                    arguments: ["source": source, "size": fontSize, "formula": formula, "compact": compact],
                    in: nil, contentWorld: .page)
                rendered = true
                onRender((result as? [String] ?? []).filter { $0.utf8.count <= 4096 })
            } catch { onFailure() }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { onFailure() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { onFailure() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onFailure() }
}

private struct AnswerSurface {
    let source: String
    let size: CGFloat
    let formula: Bool
    let compact: Bool
    let onRender: ([String]) -> Void
    let onFailure: () -> Void
}

#if os(iOS)
extension AnswerSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> AnswerBrowser {
        AnswerBrowser(source: source, fontSize: size, formula: formula, compact: compact, onRender: onRender, onFailure: onFailure)
    }
    func updateUIView(_ view: AnswerBrowser, context: Context) {}
}
#else
extension AnswerSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> AnswerBrowser {
        AnswerBrowser(source: source, fontSize: size, formula: formula, compact: compact, onRender: onRender, onFailure: onFailure)
    }
    func updateNSView(_ view: AnswerBrowser, context: Context) {}
}
#endif

struct AnswerView: View {
    let source: String
    var formula = false
    var compact = false
    var onRender: ([String]) -> Void = { _ in }
    @State private var failed = false
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 17

    var body: some View {
        if failed {
            ScrollView {
                Text(verbatim: source).textSelection(.enabled).lineSpacing(4).padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            AnswerSurface(source: source, size: compact ? 15 : size, formula: formula, compact: compact,
                          onRender: onRender) { failed = true; onRender([]) }
                .id(size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
