// SPDX-License-Identifier: GPL-3.0-or-later
import ARKit
import Combine
import CoreImage
import SwiftUI
import WebKit

struct TeleopPanel: View {
    @ObservedObject private var board = HoverboardController.shared
    @Environment(\.dismiss) private var dismiss
    @State private var neutral = false

    var body: some View {
        VStack {
            HStack {
                Button("Đóng") { board.lockMotion(); dismiss() }
                Spacer()
                Button("Mở khóa web") { board.arm(.remote) }
                    .disabled(!neutral || board.mode != .locked)
                Button("DỪNG") { board.lockMotion() }.tint(.red)
            }.buttonStyle(.borderedProminent)
            Text(board.status)
            TeleopBridge(neutral: $neutral)
        }.padding().onDisappear { board.lockMotion() }
    }
}

private struct TeleopBridge: UIViewRepresentable {
    @Binding var neutral: Bool

    func makeCoordinator() -> Bridge { Bridge($neutral) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "robart")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        context.coordinator.web = view
        if let url = Bundle.main.url(forResource: "RoBartLAN", withExtension: "html") {
            view.loadFileURL(url, allowingReadAccessTo: url)
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Bridge) {
        coordinator.close()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "robart")
        view.stopLoading()
    }

    final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var web: WKWebView?
        private let neutral: Binding<Bool>
        private let board = HoverboardController.shared
        private let ci = CIContext()
        private var stream: AnyCancellable?
        private var token = ""
        private var timestamp: TimeInterval = 0
        private var timeout: DispatchWorkItem?

        init(_ neutral: Binding<Bool>) { self.neutral = neutral; super.init() }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let bundled = Bundle.main.url(forResource: "RoBartLAN", withExtension: "html")
            decisionHandler(bundled != nil && action.request.url == bundled ? .allow : .cancel)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { close() }

        func close() {
            stream = nil
            token = ""
            timeout?.cancel()
            board.lockMotion()
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let text = message.body as? String else { return }
            if text == "ready", stream == nil {
                stream = ARSessionManager.shared.frames.receive(on: DispatchQueue.main)
                    .sink { [weak self] frame in self?.push(frame) }
                return
            }
            if text == "stop" { board.lockMotion(); neutral.wrappedValue = false; return }
            if text == "idle" { board.remotePulse("idle"); return }
            let parts = text.components(separatedBy: "|")
            guard parts.count == 2, !token.isEmpty, parts[0] == token else {
                board.lockMotion("Lệnh không hợp lệ")
                return
            }
            token = ""
            let age = ProcessInfo.processInfo.systemUptime - timestamp
            guard (0..<0.20).contains(age) else {
                neutral.wrappedValue = false
                board.lockMotion("Ảnh trễ")
                return
            }
            neutral.wrappedValue = parts[1] == "idle"
            board.remotePulse(parts[1])
        }

        // One frame in flight. The opaque ticket expires on the phone clock.
        private func push(_ frame: ARFrame) {
            guard UIApplication.shared.applicationState == .active,
                  frame.timestamp - timestamp >= 0.09 else { return }
            if !token.isEmpty && frame.timestamp - timestamp < 0.35 { return }
            timestamp = frame.timestamp
            let image = CIImage(cvPixelBuffer: frame.capturedImage)
            let scale = min(1, 480 / image.extent.width)
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let cg = ci.createCGImage(scaled, from: scaled.extent),
                  let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.48) else { return }
            token = UUID().uuidString
            web?.evaluateJavaScript("pushFrame('\(token)','\(data.base64EncodedString())')", completionHandler: nil)
            timeout?.cancel()
            let task = DispatchWorkItem { [weak self] in self?.neutral.wrappedValue = false }
            timeout = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: task)
        }
    }
}
