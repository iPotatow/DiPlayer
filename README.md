# DiPlayer

面向比亚迪横屏车机的离线音乐播放器。插入 U 盘即可按文件夹或曲目浏览音乐，播放时保留车机的状态栏和导航栏。

<img src="android/app/src/main/res/drawable-nodpi/diplayer_logo.png" alt="DiPlayer 标识" width="80" height="80">

## 安装

[下载 DiPlayer 1.7.4 ARM64 APK](dist/DiPlayer-1.7.4.apk) · 19.9 MB

适用于支持 `arm64-v8a` 的 Android 6.0（API 23）及以上车机。与 1.6 至 1.7.3 使用相同的应用 ID 和签名，支持覆盖安装。

1. 安装并打开 DiPlayer，插入存有音乐的 U 盘。
2. 点击「选择音乐目录」，在系统文件选择器中授权对应文件夹。
3. 从「文件夹」或「全部歌曲」选择曲目。将同名 `.lrc` 文件放在歌曲旁边，播放页会同步显示歌词。

应用会记住上次播放的曲目、进度和队列。队列可以调序，也可以向右拖动收起。

开始播放后，DiPlayer 注册到 Android 媒体会话。车机把媒体命令交给 DiPlayer 时，可控制上一曲、下一曲、播放、暂停和进度。

在「酷狗歌单」里用手机酷狗概念版扫码登录，可浏览账号歌单并将可下载曲目保存到 U 盘。首次下载时选择一个可写目录，歌曲会保存到其下的「酷狗下载」文件夹。

## 界面预览

![DiPlayer 浅色首页设计稿，左侧为继续播放，右侧为 U 盘曲库入口](DiPlayer%20浅色设计稿/01%20首页.png)

[查看完整浅色设计稿](DiPlayer%20浅色设计稿)

## 从源码构建

使用 Flutter 3.38.9、JDK 17、Android SDK Platform 35、Build Tools 35.0.0、NDK 27.0.12077973 和 CMake 3.22.1。

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

调试包生成在 `build/app/outputs/flutter-apk/app-debug.apk`。正式签名构建、APK 校验值及实车验证记录见 [项目交接](项目交接.md)。
