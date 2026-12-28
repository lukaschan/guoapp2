# 全剧视界

Flutter 多端短剧应用。站源请求、解析、播放与下载均在设备上完成，不依赖旧项目或自建服务。

## 站源

“全剧视界”全站源版共 11 源：红果、黄豆、剧果、野果、帝果、黄果视频、黄果 AI、黄果旧版、青空、鬼片、韩小圈。

## 安装

GitHub Releases 只发全剧视界，平台只有 Android 与 iOS：Android APK（arm64-v8a、armeabi-v7a、x86_64）、未签名 IPA。iOS 未签名 IPA 需自行签名后安装。

## AltStore 订阅源

iOS 可通过 AltStore、SideStore 等兼容应用订阅安装，版本随 Release 自动更新：

<p align="center">
<a href="https://altdirect.app/?url=https://raw.githubusercontent.com/lukaschan/guoapp2/refs/heads/main/altstore.json" target="_blank">
<img src="https://raw.githubusercontent.com/bebound/AltGallery/master/assets/add-alt-source.png" alt="Add AltSource" width="200">
</a>
</p>

手动添加时填订阅源地址：`https://raw.githubusercontent.com/lukaschan/guoapp2/refs/heads/main/altstore.json`。全剧视界 bundle ID 为 com.duanju.duanjuApp.quanjushijie。

## 核心与同步

Go 核心引用上游 Xanerix/guoapp（`upstream/` submodule），fork 自有改动放在 `fork/`，构建时以覆盖层合入：新增文件直接拷入，改动以补丁打出，补丁打不上时构建直接失败。同步工作流每隔天检查上游，有更新时自动升版、推送并触发构建发版。

红果账号可登录（手机号验证码或扫码）：追剧页有「追剧与收藏」（本地追剧与红果收藏合并）与「预约」tab，默认 tab 可在设置里选，观看记录、追剧与播放进度与红果双向同步。

局域网互联入口目前隐藏：上游核心已移除 LAN 支持，相关文件保留，待移植后再恢复。

## 构建

发布构建走 GitHub Actions：推送到 main 即构建并发布 Release。本地构建入口见 `scripts/`（`build_android.py`、`build_ios.py`）与 `.github/workflows/build.yml`。

## 说明

- 更新日志见 CHANGELOG.md，更早的记录见 GitHub Releases。
