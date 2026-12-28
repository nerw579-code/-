# 备考空间 IPA 自签续签（简中）

## 先说清（重要）
- 免费 Apple ID 自签：7 天过期，没有永久；SideStore / AltStore 可自动续签，续一次再管 7 天。
- 付费开发者账号（99 美元/年）：1 年。
- 网页加主屏幕：永久、不用续签，最稳（https://nerw579-code.github.io/-/ ）。
- **Apple ID 签名不是扫码**：没有二维码给你扫。是在 SideStore / AltStore / Sideloadly 自己的登录框里，你亲手输 Apple ID 和密码，iPhone 会弹出双重认证验证码，再把验证码输回工具。**密码和验证码不要发给任何人，包括 meme，不要发在聊天里。** 建议用一个不常用的小号 Apple ID 自签。
- meme 没法替你签名、也没法直接把 app 装进你手机：签名这一步苹果要求用你的 Apple ID，只能你自己在工具里完成。meme 能做的是把未签名 IPA 打包好、把续签工具步骤给你。

## 一、拿到未签名 IPA
推送到 GitHub 后 Actions 会自动打包（「打包未签名IPA」）。
1. 打开仓库 https://github.com/nerw579-code/- → Actions。
2. 点最新一次「打包未签名IPA」运行，等它变绿。
3. 页面底部 Artifacts 下载 `c1nta-beikao-unsigned-ipa`，解压得到 `c1nta-beikao-unsigned.ipa`，存到 iPhone「文件」里。
说明：app 里是加密版网页，打开还要输密码 c1nta370。

## 二、自签安装（选一个，推荐 SideStore）
### SideStore（手机上自动续签）
1. 电脑打开 sidestore.io，按官网指引装 SideServer；手机装 SideStore，首次用数据线连电脑配对一次。
2. 打开 SideStore → 点 + → 选 `c1nta-beikao-unsigned.ipa`。
3. 弹出登录框：输你的 Apple ID 和密码；iPhone 弹出验证码后输进去。签名安装完成，桌面出现「备考空间」。
4. 续签：SideStore 首页点 Refresh All；设置里开自动续签后，连同一 Wi-Fi 时会自动续，不用每次手动。
5. 第一次打开若提示不受信任：设置 → 通用 → VPN与设备管理 → 点你的 Apple ID → 信任。

### AltStore（电脑自动续）
1. 电脑装 AltServer 并保持运行，手机电脑同一 Wi-Fi。
2. 手机装 AltStore → 点 + 选 .ipa → 输 Apple ID 密码和验证码安装。
3. AltServer 开机自启 + AltStore 开后台刷新，会自动续签。

### Sideloadly（手动，电脑）
1. 电脑装 Sideloadly，数据线连手机，拖入 .ipa，填 Apple ID，点 Start，输验证码。
2. 每 7 天重复一次（数据不丢）。

## 三、注意
- 免费账号同时最多装 3 个自签 app（SideStore/AltStore 本身占 1 个）。
- 过期打不开不丢数据，续签后继续用；数据存在 app 本地，删 app 会丢，先别删。
- 不要把 Apple ID 密码/验证码发给任何人，只在工具自己的登录框输入。
