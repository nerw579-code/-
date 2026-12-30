import Foundation
import Capacitor
import UIKit
import WebKit

// Native glass layer BEHIND a transparent WKWebView. v2 fixes:
//  - Black background: the page only goes transparent after setEnabled
//    confirms ok:true; the host + view-controller views are painted the
//    original pale blue, and a stationary gradient view (layoutSubviews,
//    so it always covers full bounds even if created before layout) sits
//    behind everything. If the layer cannot be created, ok:false and the
//    web layer keeps its CSS glass on the pale background.
//  - Alignment: glass containers are framed exactly on the webView frame;
//    the scrolling container is shifted by -(contentOffset + adjusted
//    inset) which equals -window.scrollY, so document-coordinate rects
//    land on their elements. Rects are scaled by
//    webView.bounds.width / CSS viewport width (CSS px -> UIKit pt).
//  - Fixed elements (bottom nav / menu) go in a separate container that
//    is never scroll-shifted, using viewport coordinates from JS.
//  - Overlap: JS sends outermost containers only; buttons/checkboxes keep
//    CSS glass above the native card glass instead of a second native
//    glass shape stacked on the first.
//
// Material: iOS 26+ real UIGlassEffect (dynamic NSClassFromString so it
// compiles on older SDKs); iOS 15-25 systemUltraThinMaterialLight + rim.

private final class GlassBgView: UIView {
    private let gradient = CAGradientLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        // Original app background: pale blue, unchanged.
        gradient.colors = [
            UIColor(red: 0.886, green: 0.937, blue: 0.976, alpha: 1).cgColor, // #e2eff9
            UIColor(red: 0.933, green: 0.961, blue: 0.984, alpha: 1).cgColor, // #eef5fb
        ]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 0, y: 1)
        layer.addSublayer(gradient)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
    }
}

@objc(GlassOverlayPlugin)
public class GlassOverlayPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "GlassOverlayPlugin"
    public let jsName = "GlassOverlay"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "setRects", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "setEnabled", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clear", returnType: CAPPluginReturnPromise),
    ]

    private var bgView: GlassBgView?
    private var glassContainer: UIView?   // scroll-shifted, document coords
    private var fixedContainer: UIView?   // pinned, viewport coords
    private var pool: [UIVisualEffectView] = []
    private var active: [String: UIVisualEffectView] = [:]
    private var offsetObservation: NSKeyValueObservation?
    private var frameObservation: NSKeyValueObservation?
    private let maxViews = 80
    private let pale = UIColor(red: 0.886, green: 0.937, blue: 0.976, alpha: 1) // #e2eff9

    // MARK: setup

    private func ensureLayer() -> Bool {
        if glassContainer != nil { return true }
        guard let webView = bridge?.webView, let host = webView.superview else { return false }

        // Never black: paint every backdrop the original pale blue first.
        host.backgroundColor = pale
        bridge?.viewController?.view.backgroundColor = pale
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear

        let bg = GlassBgView(frame: host.bounds)
        bg.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.insertSubview(bg, belowSubview: webView)
        bgView = bg

        func makeContainer() -> UIView {
            let c = UIView(frame: webView.frame)
            c.isUserInteractionEnabled = false
            c.clipsToBounds = false
            c.backgroundColor = .clear
            host.insertSubview(c, belowSubview: webView)
            return c
        }
        // Order: bg (bottom) -> glass -> fixed -> webView (top).
        let glass = makeContainer()
        let fixed = makeContainer()
        glassContainer = glass
        fixedContainer = fixed

        // Keep containers glued to the webView frame (rotation / safe area).
        frameObservation = webView.observe(\.frame, options: [.initial, .new]) { [weak self] wv, _ in
            guard let self = self else { return }
            self.glassContainer?.frame = wv.frame
            self.fixedContainer?.frame = wv.frame
            self.applyScrollShift(wv)
        }
        // Synchronous scroll follow. contentOffset + adjustedContentInset
        // == window.scrollY in CSS px == UIKit pt at scale 1, so shifting
        // by its negative maps document coords onto the viewport exactly.
        offsetObservation = webView.scrollView.observe(\.contentOffset, options: [.initial, .new]) { [weak self] _, _ in
            guard let self = self, let wv = self.bridge?.webView else { return }
            self.applyScrollShift(wv)
        }
        return true
    }

    private func applyScrollShift(_ webView: WKWebView) {
        let sv = webView.scrollView
        let x = sv.contentOffset.x + sv.adjustedContentInset.left
        let y = sv.contentOffset.y + sv.adjustedContentInset.top
        glassContainer?.transform = CGAffineTransform(translationX: -x, y: -y)
        fixedContainer?.transform = .identity
    }

    private func teardown() {
        offsetObservation?.invalidate(); offsetObservation = nil
        frameObservation?.invalidate(); frameObservation = nil
        for (_, view) in active { view.removeFromSuperview() }
        active.removeAll(); pool.removeAll()
        glassContainer?.removeFromSuperview(); glassContainer = nil
        fixedContainer?.removeFromSuperview(); fixedContainer = nil
        bgView?.removeFromSuperview(); bgView = nil
        if let webView = bridge?.webView {
            webView.isOpaque = true
            webView.backgroundColor = pale
            webView.scrollView.backgroundColor = pale
        }
    }

    private func makeGlassView() -> UIVisualEffectView {
        let effect: UIVisualEffect
        if #available(iOS 26.0, *),
           let glassClass = NSClassFromString("UIGlassEffect") as? UIVisualEffect.Type {
            let glass = glassClass.init()
            // Light tint so glass over the pale background stays pale,
            // never smoky/black. Guarded: property exists on iOS 26.
            if glass.responds(to: Selector(("setTintColor:"))) {
                glass.setValue(UIColor.white.withAlphaComponent(0.35), forKey: "tintColor")
            }
            if glass.responds(to: Selector(("setIsInteractive:"))) {
                glass.setValue(false, forKey: "isInteractive")
            }
            effect = glass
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
            if on {
                let ok = self.ensureLayer()
                self.bgView?.isHidden = !ok
                self.glassContainer?.isHidden = !ok
                self.fixedContainer?.isHidden = !ok
                // ok:false -> JS keeps CSS glass; page never goes transparent.
                call.resolve(["enabled": on, "ok": ok])
            } else {
                self.teardown()
                call.resolve(["enabled": false, "ok": true])
            }
        }
    }

    // items: [{id, x, y, w, h, r, fixed}] CSS px; document coords for
    // scrolling elements, viewport coords for fixed ones. vw = CSS
    // viewport width, used to scale CSS px -> UIKit pt.
    @objc func setRects(_ call: CAPPluginCall) {
        let items = call.getArray("items", JSObject.self) ?? []
        let vw = call.getDouble("vw") ?? 0
        DispatchQueue.main.async {
            guard self.ensureLayer(),
                  let glass = self.glassContainer,
                  let fixedBox = self.fixedContainer,
                  let webView = self.bridge?.webView else {
                call.resolve(["applied": 0, "ok": false]); return
            }
            let scale = vw > 0 ? webView.bounds.width / CGFloat(vw) : 1
            var seen = Set<String>()
            var applied = 0
            for item in items.prefix(self.maxViews) {
                guard let id = item["id"] as? String,
                      let x = item["x"] as? Double, let y = item["y"] as? Double,
                      let w = item["w"] as? Double, let h = item["h"] as? Double,
                      w > 4, h > 4 else { continue }
                let r = (item["r"] as? Double) ?? 16
                let isFixed = (item["fixed"] as? Bool) ?? false
                seen.insert(id)
                let view: UIVisualEffectView
                if let existing = self.active[id] {
                    view = existing
                } else if let reused = self.pool.popLast() {
                    view = reused
                    self.active[id] = view
                } else {
                    view = self.makeGlassView()
                    self.active[id] = view
                }
                let target = isFixed ? fixedBox : glass
                if view.superview !== target { target.addSubview(view) }
                view.frame = CGRect(x: CGFloat(x) * scale, y: CGFloat(y) * scale,
                                    width: CGFloat(w) * scale, height: CGFloat(h) * scale)
                view.layer.cornerRadius = CGFloat(r) * scale
                applied += 1
            }
            for (id, view) in self.active where !seen.contains(id) {
                view.removeFromSuperview()
                if self.pool.count < self.maxViews { self.pool.append(view) }
                self.active.removeValue(forKey: id)
            }
            call.resolve(["applied": applied, "ok": true])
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
