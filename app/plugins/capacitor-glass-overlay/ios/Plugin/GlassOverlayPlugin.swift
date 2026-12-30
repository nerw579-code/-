import Foundation
import Capacitor
import UIKit
import WebKit

// Native glass layer BEHIND a transparent WKWebView. v3 fixes on top of v2:
//  - Clip wrapper: an untransformed, clipsToBounds wrapper framed exactly
//    on the webView holds the scrolling + fixed containers, so glass for
//    offscreen cards (JS sends one viewport of margin) can never paint
//    outside the webView into the safe areas where web content is clipped.
//    (Clipping the scrolling container itself would move the clip rect
//    with its transform and cut off on-screen cards.)
//  - No frame-under-transform: the scrolling container is positioned via
//    bounds + center only (frame is undefined when transform != identity,
//    which is the case whenever the page is scrolled during a resize).
//  - Scroll shift is multiplied by the CSS px -> pt scale, matching the
//    scaled rects; unscaled shift misaligns by scroll*(scale-1) on zoom.
//  - Shadow wrapper: each glass shape is a clear wrapper (shadow, explicit
//    shadowPath) around a clipped UIVisualEffectView; clipsToBounds on the
//    effect view itself used to clip its own shadow away.
//  - Stale hierarchy: if the webView/host changed since the layer was
//    built, tear down and rebuild instead of reporting ok with the layer
//    stranded in the old hierarchy (transparent page, no glass behind it).
// v2 fixes kept: page only goes transparent after setEnabled confirms
// ok:true; host + view-controller painted the original pale blue; gradient
// background via layoutSubviews; fixed elements pinned in viewport coords;
// outermost containers only from JS; UIGlassEffect tinted pale.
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
    private var clipWrapper: UIView?      // = webView frame, clips, no transform
    private var glassContainer: UIView?   // scroll-shifted, document coords
    private var fixedContainer: UIView?   // pinned, viewport coords
    private var pool: [UIView] = []
    private var active: [String: UIView] = [:]
    private var offsetObservation: NSKeyValueObservation?
    private var frameObservation: NSKeyValueObservation?
    private var lastScale: CGFloat = 1
    private let maxViews = 80
    private let pale = UIColor(red: 0.886, green: 0.937, blue: 0.976, alpha: 1) // #e2eff9

    // MARK: setup

    private func ensureLayer() -> Bool {
        guard let webView = bridge?.webView, let host = webView.superview else { return false }
        if glassContainer != nil {
            // Layer exists: only trust it if it still lives in the current
            // webView's hierarchy; otherwise rebuild from scratch.
            if clipWrapper?.superview === host && bgView?.superview === host {
                return true
            }
            teardown()
        }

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

        // Order: bg (bottom) -> clipWrapper -> webView (top).
        let clip = UIView(frame: webView.frame)
        clip.isUserInteractionEnabled = false
        clip.clipsToBounds = true
        clip.backgroundColor = .clear
        host.insertSubview(clip, belowSubview: webView)
        clipWrapper = clip

        func makeContainer() -> UIView {
            let c = UIView(frame: clip.bounds)
            c.isUserInteractionEnabled = false
            c.clipsToBounds = false
            c.backgroundColor = .clear
            clip.addSubview(c)
            return c
        }
        // Inside clip: glass (scrolling) below fixed (pinned).
        let glass = makeContainer()
        let fixed = makeContainer()
        glassContainer = glass
        fixedContainer = fixed
        layoutContainers()
        applyScrollShift(webView)

        // Keep the clip wrapper glued to the webView frame (rotation /
        // safe area). Wrapper transform is identity, so frame is safe;
        // inner containers are laid out via bounds + center only.
        frameObservation = webView.observe(\.frame, options: [.new]) { [weak self] wv, _ in
            guard let self = self else { return }
            self.clipWrapper?.frame = wv.frame
            self.layoutContainers()
            self.applyScrollShift(wv)
        }
        // Synchronous scroll follow. contentOffset + adjustedContentInset
        // == window.scrollY in CSS px, so shifting by its negative (times
        // the CSS px -> pt scale) maps document coords onto the viewport.
        offsetObservation = webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
            guard let self = self, let wv = self.bridge?.webView else { return }
            self.applyScrollShift(wv)
        }
        return true
    }

    private func layoutContainers() {
        guard let clip = clipWrapper else { return }
        let size = clip.bounds.size
        for container in [glassContainer, fixedContainer] {
            guard let c = container else { continue }
            // bounds + center, never frame: glassContainer carries the
            // scroll transform whenever the page is scrolled.
            c.bounds = CGRect(origin: .zero, size: size)
            c.center = CGPoint(x: size.width / 2, y: size.height / 2)
        }
    }

    private func applyScrollShift(_ webView: WKWebView) {
        let sv = webView.scrollView
        let x = (sv.contentOffset.x + sv.adjustedContentInset.left) * lastScale
        let y = (sv.contentOffset.y + sv.adjustedContentInset.top) * lastScale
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
        clipWrapper?.removeFromSuperview(); clipWrapper = nil
        bgView?.removeFromSuperview(); bgView = nil
        lastScale = 1
        if let webView = bridge?.webView {
            webView.isOpaque = true
            webView.backgroundColor = pale
            webView.scrollView.backgroundColor = pale
        }
    }

    // Clear wrapper carries the shadow; inner effect view clips to the
    // rounded rect. (Shadow + clipsToBounds on one view = no shadow.)
    private func makeGlassView() -> UIView {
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
        let inner = UIVisualEffectView(effect: effect)
        inner.isUserInteractionEnabled = false
        inner.clipsToBounds = true
        inner.layer.borderWidth = 1
        inner.layer.borderColor = UIColor.white.withAlphaComponent(0.65).cgColor
        inner.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        let wrapper = UIView()
        wrapper.isUserInteractionEnabled = false
        wrapper.backgroundColor = .clear
        wrapper.layer.shadowColor = UIColor.black.cgColor
        wrapper.layer.shadowOpacity = 0.08
        wrapper.layer.shadowRadius = 8
        wrapper.layer.shadowOffset = CGSize(width: 0, height: 3)
        inner.frame = wrapper.bounds
        wrapper.addSubview(inner)
        return wrapper
    }

    // MARK: JS API

    @objc func setEnabled(_ call: CAPPluginCall) {
        let on = call.getBool("enabled") ?? true
        DispatchQueue.main.async {
            if on {
                let ok = self.ensureLayer()
                self.bgView?.isHidden = !ok
                self.clipWrapper?.isHidden = !ok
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
            self.clipWrapper?.isHidden = false
            self.bgView?.isHidden = false
            let scale = vw > 0 ? webView.bounds.width / CGFloat(vw) : 1
            if scale != self.lastScale {
                self.lastScale = scale
                self.applyScrollShift(webView)
            }
            var seen = Set<String>()
            var applied = 0
            for item in items.prefix(self.maxViews) {
                guard let id = item["id"] as? String,
                      let x = item["x"] as? Double, let y = item["y"] as? Double,
                      let w = item["w"] as? Double, let h = item["h"] as? Double,
                      w > 4, h > 4 else { continue }
                if seen.contains(id) { continue }
                let r = (item["r"] as? Double) ?? 16
                let isFixed = (item["fixed"] as? Bool) ?? false
                seen.insert(id)
                let view: UIView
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
                let frame = CGRect(x: CGFloat(x) * scale, y: CGFloat(y) * scale,
                                   width: CGFloat(w) * scale, height: CGFloat(h) * scale)
                let radius = CGFloat(r) * scale
                view.frame = frame
                view.layer.cornerRadius = radius
                view.layer.shadowPath = UIBezierPath(
                    roundedRect: CGRect(origin: .zero, size: frame.size),
                    cornerRadius: radius).cgPath
                if let inner = view.subviews.first {
                    inner.frame = view.bounds
                    inner.layer.cornerRadius = radius
                }
                applied += 1
            }
            // Snapshot keys first: never mutate a dictionary mid-iteration.
            let staleIds = self.active.keys.filter { !seen.contains($0) }
            for id in staleIds {
                guard let view = self.active.removeValue(forKey: id) else { continue }
                view.removeFromSuperview()
                if self.pool.count < self.maxViews { self.pool.append(view) }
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
