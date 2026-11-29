import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Avoids a retain cycle between WKUserContentController and the coordinator.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

struct EPUBWebView {
    let fileURL: URL
    let rootURL: URL
    let css: String
    let initialFraction: Double
    let onScroll: (Double) -> Void
    let onOpenChapter: (URL) -> Void
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    static func bootstrap(css: String) -> String {
        let b64 = Data(css.utf8).base64EncodedString()
        return """
        (function(){
          if(!document.querySelector('meta[name=viewport]')){
            var m=document.createElement('meta'); m.name='viewport';
            m.content='width=device-width, initial-scale=1';
            (document.head||document.documentElement).appendChild(m);
          }
          window.__applyCSS = function(css){
            var s=document.getElementById('__reader_style');
            if(!s){ s=document.createElement('style'); s.id='__reader_style';
                    (document.head||document.documentElement).appendChild(s); }
            s.textContent=css;
          };
          window.__applyCSS(atob('\(b64)'));
          document.addEventListener('click', function(e){
            if(e.target.closest && e.target.closest('a')) return;
            var sel=window.getSelection();
            if(sel && sel.toString().length>0) return;
            window.webkit.messageHandlers.tap.postMessage(1);
          });
          var t=null;
          window.addEventListener('scroll', function(){
            if(t) return;
            t=setTimeout(function(){
              t=null;
              var h=document.documentElement.scrollHeight-window.innerHeight;
              window.webkit.messageHandlers.scroll.postMessage(h>0 ? window.scrollY/h : 0);
            },300);
          });
        })();
        """
    }

    fileprivate func makeWebView(_ c: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakScriptHandler(c), name: "scroll")
        config.userContentController.add(WeakScriptHandler(c), name: "tap")
        let web = WKWebView(frame: .zero, configuration: config)
        #if os(iOS)
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        #else
        web.setValue(false, forKey: "drawsBackground")
        #endif
        web.navigationDelegate = c
        c.sync(web, self)
        return web
    }

    fileprivate func updateWebView(_ web: WKWebView, _ c: Coordinator) {
        c.sync(web, self)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: EPUBWebView
        var loadedFile: URL?
        var appliedCSS = ""
        var pendingFraction = 0.0

        init(_ p: EPUBWebView) { parent = p }

        func sync(_ web: WKWebView, _ p: EPUBWebView) {
            parent = p
            if loadedFile != p.fileURL {
                loadedFile = p.fileURL
                pendingFraction = p.initialFraction
                appliedCSS = p.css
                let ucc = web.configuration.userContentController
                ucc.removeAllUserScripts()
                ucc.addUserScript(WKUserScript(source: EPUBWebView.bootstrap(css: p.css),
                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
                web.loadFileURL(p.fileURL, allowingReadAccessTo: p.rootURL)
            } else if appliedCSS != p.css {
                applyCSS(web)
            }
        }

        func applyCSS(_ web: WKWebView) {
            appliedCSS = parent.css
            let b64 = Data(parent.css.utf8).base64EncodedString()
            web.evaluateJavaScript("window.__applyCSS && window.__applyCSS(atob('\(b64)'))")
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            applyCSS(web)
            if pendingFraction > 0 {
                let f = pendingFraction
                pendingFraction = 0
                web.evaluateJavaScript("""
                setTimeout(function(){
                  var h=document.documentElement.scrollHeight-window.innerHeight;
                  window.scrollTo(0, h*\(f));
                },150);
                """)
            }
        }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url else {
                decisionHandler(.allow); return
            }
            if url.isFileURL {
                var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                comps?.fragment = nil
                let target = comps?.url?.resolvingSymlinksInPath()
                if target == loadedFile?.resolvingSymlinksInPath() {
                    decisionHandler(.allow)          // same-page anchor
                } else {
                    decisionHandler(.cancel)
                    parent.onOpenChapter(url)
                }
            } else {
                decisionHandler(.cancel)
                #if os(macOS)
                NSWorkspace.shared.open(url)
                #else
                UIApplication.shared.open(url)
                #endif
            }
        }

        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.name {
            case "scroll":
                if let f = message.body as? Double { parent.onScroll(f) }
            case "tap":
                parent.onTap()
            default:
                break
            }
        }
    }
}

#if os(macOS)
extension EPUBWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView(context.coordinator) }
    func updateNSView(_ nsView: WKWebView, context: Context) { updateWebView(nsView, context.coordinator) }
}
#else
extension EPUBWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView(context.coordinator) }
    func updateUIView(_ uiView: WKWebView, context: Context) { updateWebView(uiView, context.coordinator) }
}
#endif
