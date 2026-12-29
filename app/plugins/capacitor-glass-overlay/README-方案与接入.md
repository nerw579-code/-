# 卡片/选框/按钮原生玻璃 — 可行方案（原型已实现）

## 关键思路：玻璃层放在 WebView「下面」，不是上面
- 盖在上面：玻璃会折射/模糊底下的文字（看不清），还要处理点击穿透。
- 放在下面：网页背景和卡片/按钮填充变透明，原生玻璃形状从每个元素正下方透出来；
  文字在网页层保持清晰，所有点击照常由网页处理，**不需要点击穿透**。
- 原生层同时画原来的淡蓝渐变背景，背景不变，只是质感换成原生玻璃。

## 四个难点怎么解
1. **rect 同步**：JS 只在布局变化时（MutationObserver/resize，80ms 防抖）把
   `.card, button, .chk, .bottomnav` 等元素的文档坐标 rect 发给原生；
   CSS px 与 UIKit point 在 WKWebView 默认缩放下 1:1。
2. **滚动跟随**：原生 KVO 监听 `scrollView.contentOffset`，主线程同步平移整个
   玻璃容器。滚动时零 JS 桥流量，不抖不滞后；背景渐变单独保持静止。
3. **视图池**：`UIVisualEffectView` 复用池，上限 80 个；JS 只发视口上下各一屏
   内的元素，滚动停下 160ms 后补发窗口。list 再长也只渲染附近的玻璃。
4. **点击**：玻璃层 `isUserInteractionEnabled=false` 且在 WebView 之下，
   选框/按钮点击完全不受影响。

## 材质与版本（诚实说明）
- iOS 26+：真正的 `UIGlassEffect`（苹果 Liquid Glass 同源）。
  用 `NSClassFromString` 动态实例化，所以 **Xcode 16.4 / iOS 18 SDK 也能编译**，
  不用升级 Codemagic 的 Xcode。
- iOS 15–25：降级 `UIBlurEffect.systemUltraThinMaterialLight` + 白色高光边，
  这是 iOS 18 系统栏同族材质，最接近的原生质感。
- 网页版/Mac 版：插件不运行，继续用现有 CSS 玻璃兜底。

## 原型文件（已写好，未推送，避免与正在改页面的任务冲突）
- `ios/Plugin/GlassOverlayPlugin.swift` — 原生插件（玻璃层/池/KVO/动态玻璃类）
- `CapacitorGlassOverlay.podspec` + `package.json` — Capacitor 本地插件包
- `src/index.js` — 网页侧 rect 收集（已 node --check 通过）

## 接入步骤（打包时做）
1. `app/package.json` dependencies 加：
   `"capacitor-glass-overlay": "file:./plugins/capacitor-glass-overlay"`
2. 五页内联 `src/index.js` 内容，页尾调用 `GlassOverlayWeb.start()`；
   并加透明化 CSS（仅 `html.native-glass` 时生效，网页版不受影响）：
   ```css
   html.native-glass body{background:transparent!important}
   html.native-glass .card,html.native-glass .hero,html.native-glass button,
   html.native-glass .chk,html.native-glass .bottomnav,html.native-glass .sheet{
     background:transparent!important;backdrop-filter:none!important;
     -webkit-backdrop-filter:none!important;box-shadow:none!important;
     border-color:transparent!important}
   ```
3. `npx cap sync ios`（Codemagic 已有此步）→ pod install 自动带入插件 → 打包。
4. 真机验收：滚动 list 看玻璃是否贴合卡片/选框/按钮、点击是否正常、
   勾选/删除后玻璃是否跟随增删。

## 风险
- 本地无 Xcode/Swift 工具链，原型未经编译验证；首次 Codemagic 构建可能报
  Swift 小错，看日志修一轮即可。
- 元素动画（弹窗弹性、页面过渡）期间 rect 是静态快照，玻璃会短暂错位；
  动画结束 MutationObserver 会补发对齐。可接受，或动画元素不纳入 selector。
- WKWebView 橡皮筋回弹时 contentOffset 为负，容器同步平移，行为一致。
