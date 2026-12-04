# DiPlayer

为比亚迪 1080p 横屏车机做的离线音乐播放器。用 U 盘带上自己的曲库，上车后接着上次的曲目、进度和队列继续听。

![DiPlayer · Offline music for car head units](assets/banner.webp)

## 安装与使用

[下载 DiPlayer ARM64 Release](https://github.com/iPotatow/DiPlayer/actions/workflows/flutter-android.yml)

支持在线更新的版本可从车机首页打开「检查更新」，无需输入口令。安装由 Android 系统确认。

ARM64 包适用于 Android 6.0（API 23）及以上、支持 `arm64-v8a` 的车机。从新版开始，DiPlayer 使用应用 ID `com.diplayer.music`，安装时会与迁移前的版本并存，需要重新授权音乐目录。界面按 **1920 × 1080 横屏**设计。

1. 安装 APK，插入装有音乐的 U 盘。
2. 打开 DiPlayer，点击「选择音乐目录」，授权 U 盘上的音乐文件夹。
3. 从「歌单」或「全部歌曲」开始播放。把同名 `.lrc` 文件放在歌曲旁边，播放页即可显示同步歌词。

## 车机界面

![DiPlayer 横屏首页，左侧是播放控制，右侧是 U 盘曲库](assets/features.webp)

*当前源码的 1080p 界面，使用示例曲库渲染。* [查看早期浅色设计稿](DiPlayer%20浅色设计稿)

- **找歌和整理曲库** · 按歌单、曲目或歌手浏览。U 盘中的音乐目录会自动显示为歌单。搜索支持歌名、歌手、文件名、歌单名和中文拼音。收藏、最近播放和本地歌单可离线使用。
- **续播和调整队列** · 拔出 U 盘时保存当前曲目、进度和队列，重新连接原目录后可手动续播。队列支持插播、调序和移除歌曲。车机将媒体命令交给 DiPlayer 时，可控制切歌、播放、暂停和进度。

## 酷狗概念版歌单

在「曲库 → 歌单 → 我的酷狗歌单」中，用手机酷狗音乐概念版扫码确认，即可联网查看自建和收藏的歌单。登录凭证由 Android 系统密钥库加密保存在本机，可在歌单页退出登录。

歌单详情的「更换音源」支持填写兼容酷狗（`kg`）的洛雪音源 HTTPS 链接。默认使用经校验的 [Hello World 音源](https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/main/helloworld/latest.js)。

单曲和整张歌单均保存到所选 U 盘目录下的同名歌单子目录。每个歌单内，同一首歌的同一音质只保存一份。

接口参考 [KugouMusic.NET](https://github.com/Linsxyx/KugouMusic.NET) 和 [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi)。

## 从源码构建

需要 Flutter 3.38.9、JDK 17、Android SDK Platform 35、Build Tools 35.0.0、NDK 27.0.12077973 和 CMake 3.22.1。

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

调试包生成于 `build/app/outputs/flutter-apk/app-debug.apk`。正式签名、测试包校验值和待验证的实车项目见[项目交接](项目交接.md)。

## 许可证

项目源码采用 [MIT 许可证](LICENSE)。第三方依赖遵循各自的许可证。
