import Foundation
import Capacitor
import UIKit
import WebKit

// Native glass layer BEHIND a transparent WKWebView.
//
// Why behind, not above:
//  - Above: glass refracts/blurs the text under it -> unreadable, and it eats touches.
//  - Behind: page background + card/button fills become transparent in the web
//    layer, native glass shapes show through exactly under each element, while
//    text stays crisp on top and every tap is handled by the web layer as before.
//    No click-through hacks needed at all.
//
// Scroll tracking without per-frame JS:
//  - JS sends element rects in *document* coordinates, only on layout change
//    (MutationObserver / resize, debounced).
//  - Native KVO-observes WKWebView.scrollView.contentOffset and shifts the
//    whole glass container by -offset on the main thread, synchronously with
//    scrolling. Zero bridge traffic while scrolling, no lag/jitter.
//
// Material:
//  - iOS 26+: real UIGlassEffect (Apple Liquid Glass), instantiated dynamically
//    via NSClassFromString so the project still compiles with Xcode 16.4 /
//    iOS 18 SDK (UIGlassEffect is not in that SDK).
//  - iOS 15-25: UIBlurEffect .systemUltraThinMaterialLight + hairline highlight,
//    the closest system material (same family as iOS 18 chrome).
//
// Pooling: UIVisualEffectViews are reused from a pool, capped; JS only sends
// elements near the viewport (IntersectionObserver with margin).

@objc(GlassOverlayPlugin)
public class GlassOverlayPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "GlassOverlayPlugin"
    public let jsName = "GlassOverlay"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "setRects", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setEnabled", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clear", returnType: CAPPluginReturnPromise),
    ]

    private var container: UIView?
    private var bgLayer: CAGradientLayer?
    private var pool: [UIVisualEffectView] = []
    private var active: [String: UIVisualEffectView] = [:]
    private var offsetObservation: NSKeyValueObservation?
    private let maxViews = 80
    private var enabled = false

    // MARK: setup

    private func ensureLayer() -> Bool {
        if container != nil { return true }
        guard let webView = bridge?.webView, let host = webView.superview else { return false }

        // Make the web layer transparent so native glass shows through.
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear

        let c = UIView(frame: host.bounds)
        c.isUserInteractionEnabled = false
        c.clipsToBounds = true
        c.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        // Original app background (淡蓝渐变) painted natively behind the glass.
        let g = CAGradientLayer()
        g.frame = c.bounds
        g.colors = [
            UIColor(red: 0.92, green: 0.97, blue: 1.00, alpha: 1).cgColor,
            UIColor(red: 0.85, green: 0.94, blue: 0.98, alpha: 1).cgColor,
            UIColor(red: 0.93, green: 0.99, blue: 0.96, alpha: 1).cgColor,
        ]
        g.startPoint = CGPoint(x: 0, y: 0)
        g.endPoint = CGPoint(x: 1, y: 1)
        c.layer.addSublayer(g)
        bgLayer = g

        host.insertSubview(c, belowSubview: webView)
        container = c

        // Synchronous scroll follow: shift container opposite the offset.
        offsetObservation = webView.scrollView.observe(\.contentOffset, options: [.initial, .new]) { [weak self] sv, _ in
            guard let self = self, let c = self.container else { return }
            let y = sv.contentOffset.y + sv.adjustedContentInset.top
            c.transform = CGAffineTransform(translationX: 0, y: -y)
            // Keep the background gradient stationary (it is page chrome, not content).
            self.bgLayer?.frame = CGRect(x: 0, y: y, width: c.bounds.width, height: c.bounds.height)
        }
        return true
    }

    private func makeGlassView() -> UIVisualEffectView {
        let effect: UIVisualEffect
        if #available(iOS 26.0, *),
           let glassClass = NSClassFromString("UIGlassEffect") as? UIVisualEffect.Type {
            effect = glassClass.init()
        } else {
            effect = UIBlurEffect(style: .systemUltraThinMaterialLight)
        }
        let v = UIVisualEffectView(effect: effect)
        v.isUserInteractionEnabled = false
        v.clipsToBounds = true
        v.layer.borderWidth = 1
        v.layer.borderColor = UIColor.white.withAlphaComponent(0.65).cgColor
        v.layer.shadowColor = UIColor.black.cgColor
        v.layer.shadowOpacity = 0.08
        v.layer.shadowRadius = 8
        v.layer.shadowOffset = CGSize(width: 0, height: 3)
        return v
    }

    // MARK: JS API

    @objc func setEnabled(_ call: CAPPluginCall) {
        let on = call.getBool("enabled") ?? true
        DispatchQueue.main.async {
            self.enabled = on
            if on {
                _ = self.ensureLayer()
                self.container?.isHidden = false
            } else {
                self.container?.isHidden = true
            }
            call.resolve(["enabled": on])
        }
    }

    // items: [{id, x, y, w, h, r}] in CSS px, document coordinates.
    // CSS px map 1:1 to UIKit points in WKWebView at default zoom.
    @objc func setRects(_ call: CAPPluginCall) {
        let items = call.getArray("items", JSObject.self) ?? []
        DispatchQueue.main.async {
            guard self.ensureLayer(), let c = self.container else {
                call.resolve(["applied": 0]); return
            }
            var seen = Set<String>()
            var applied = 0
            for item in items.prefix(self.maxViews) {
                guard let id = item["id"] as? String,
                      let x = item["x"] as? Double, let y = item["y"] as? Double,
                      let w = item["w"] as? Double, let h = item["h"] as? Double,
                      w > 4, h > 4 else { continue }
                let r = (item["r"] as? Double) ?? 16
                seen.insert(id)
                let view: UIVisualEffectView
                if let existing = self.active[id] {
                    view = existing
                } else if let reused = self.pool.popLast() {
                    view = reused
                    c.addSubview(view)
                    self.active[id] = view
                } else {
                    view = self.makeGlassView()
                    c.addSubview(view)
                    self.active[id] = view
                }
                view.frame = CGRect(x: x, y: y, width: w, height: h)
                view.layer.cornerRadius = CGFloat(r)
                applied += 1
            }
            // Recycle views whose elements left the sent set.
            for (id, view) in self.active where !seen.contains(id) {
                view.removeFromSuperview()
                if self.pool.count < self.maxViews { self.pool.append(view) }
                self.active.removeValue(forKey: id)
            }
            call.resolve(["applied": applied])
        }
    }

    @objc func clear(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            for (_, view) in self.active { view.removeFromSuperview() }
            self.active.removeAll()
            call.resolve()
        }
    }
}
