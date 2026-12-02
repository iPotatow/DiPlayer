# DiPlayer

面向比亚迪横屏车机的离线音乐播放器。插入 U 盘即可按文件夹或曲目浏览音乐，播放时保留车机的状态栏和导航栏。

<img src="android/app/src/main/res/drawable-nodpi/diplayer_logo.png" alt="DiPlayer 标识" width="80" height="80">

## 安装

[下载 DiPlayer 1.7.7 ARM64 测试 APK](dist/DiPlayer-1.7.7-arm64-test-signed.apk) · 21.5 MB

适用于支持 `arm64-v8a` 的 Android 6.0（API 23）及以上车机。此包使用测试证书，无法覆盖使用原发布证书签名的版本。

1. 安装并打开 DiPlayer，插入存有音乐的 U 盘。
2. 点击「选择音乐目录」，在系统文件选择器中授权对应文件夹。
3. 从「文件夹」或「全部歌曲」选择曲目。将同名 `.lrc` 文件放在歌曲旁边，播放页会同步显示歌词。

应用会记住上次播放的曲目、进度和队列。队列可以调序，也可以向右拖动收起。

开始播放后，DiPlayer 注册到 Android 媒体会话。车机把媒体命令交给 DiPlayer 时，可控制上一曲、下一曲、播放、暂停和进度。

## 界面预览

![DiPlayer 浅色首页设计稿，左侧为继续播放，右侧为 U 盘曲库入口](DiPlayer%20浅色设计稿/01%20首页.png)

[查看完整浅色设计稿](DiPlayer%20浅色设计稿)

## 当前源码功能

当前工作区的曲库支持搜索歌名、歌手、专辑、文件名和文件夹，也可输入中文关键字的全拼或拼音首字母。曲库里可以按专辑浏览，也可以管理收藏、最近播放和离线歌单。曲目菜单提供「下一首播放」「加入队尾」，播放队列可以移除单曲或清空待播，并支持随机播放、列表循环和单曲循环。

应用会先显示上次扫描的曲库，再增量读取 U 盘。曲库可以手动刷新或取消扫描。U 盘断开时会保存当前曲目、队列和进度，重新连上原目录后，可手动继续播放。

在「本地曲库 → 收藏与歌单 → 我的酷狗歌单」中，用手机酷狗音乐概念版扫码并确认。登录后可联网查看账号中的自建、收藏歌单及曲目。歌单页默认使用 [Hello World 洛雪音源](https://raw.githubusercontent.com/pdone/lx-music-source/main/helloworld/latest.js)。首次使用时联网获取 260925 版脚本，校验后缓存。也可选择「更换音源」，导入支持酷狗（`kg`）的洛雪自定义源 `.js` 文件，手动导入的音源优先使用。酷狗登录用于读取歌单，下载经由自定义源的 `musicUrl` 获取音频地址。导入后，从该音源声明支持的 128 kbps MP3、320 kbps MP3 和 FLAC 无损中选择音质，再下载单曲或整张歌单。首次下载时选择 U 盘可写目录，歌曲保存在「酷狗下载」子文件夹。同一曲目的同一音质只保存一份，选择当前曲库目录时，完成后会自动刷新曲库。 Android 使用系统密钥库加密保存在本机的登录凭证，可在歌单页退出登录。接口参考 [KugouMusic.NET](https://github.com/Linsxyx/KugouMusic.NET) 和 [KuGouMusicApi](https://github.com/MakcRe/KuGouMusicApi)。

## 从源码构建

使用 Flutter 3.38.9、JDK 17、Android SDK Platform 35、Build Tools 35.0.0、NDK 27.0.12077973 和 CMake 3.22.1。

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

调试包生成在 `build/app/outputs/flutter-apk/app-debug.apk`。正式签名构建、APK 校验值及实车验证记录见 [项目交接](项目交接.md)。
