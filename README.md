# DiPlayer

为比亚迪 1080p 横屏车机做的离线音乐播放器。用 U 盘带上自己的曲库，上车后接着上次的曲目、进度和队列继续听。

![DiPlayer · Offline music for car head units](assets/banner.webp)

## 安装与使用

[下载 DiPlayer ARM64](https://github.com/iPotatow/DiPlayer/releases/latest)

支持在线更新的版本可从车机首页打开「检查更新」，无需输入口令。安装由 Android 系统确认。

ARM64 包适用于 Android 6.0（API 23）及以上、支持 `arm64-v8a` 的车机。从新版开始，DiPlayer 使用应用 ID `com.diplayer.music`，安装时会与迁移前的版本并存，需要重新授权音乐目录。界面按 **1920 × 1080 横屏**设计。

1. 安装 APK，插入装有音乐的 U 盘。
2. 打开 DiPlayer，点击「选择音乐目录」，授权 U 盘上的音乐文件夹。
3. 从「歌单」或「全部歌曲」开始播放。把同名 `.lrc` 文件放在歌曲旁边，播放页即可显示同步歌词。

## U 盘清理

在「设置 → 清理 Mac ._ 文件」中选择目录，先预览数量和文件名示例，再确认删除。包含子目录，只处理带有 AppleDouble 文件头的 `._` 辅助文件。清理会丢失这些文件保存的 Mac 扩展属性等信息，无法撤销。请保持 U 盘连接，清理完成后查看未删除数量。选择清理目录不会更换音乐目录。

Android 曲库按 128 首一批传输，扫描完成后统一切换曲库。新版首次扫描会重建旧索引。

## 车机界面

![DiPlayer 横屏首页，左侧是播放控制，右侧是 U 盘曲库](assets/features.webp)

*当前源码的 1080p 界面，使用示例曲库渲染。*

[车机界面审查与验证范围](docs/car-ui-review.md)

- **找歌和整理曲库** · 按歌单、曲目或歌手浏览。U 盘中的音乐目录会自动显示为歌单。搜索支持歌名、歌手、文件名、歌单名和中文拼音。收藏、最近播放和本地歌单可离线使用。
- **续播和调整队列** · 拔出 U 盘时保存当前曲目、进度和队列，重新连接原目录后可手动续播。队列支持插播、调序和移除歌曲。车机将媒体命令交给 DiPlayer 时，可控制切歌、播放、暂停和进度。

## 酷狗概念版歌单

在「曲库 → 歌单 → 我的酷狗歌单」中，用手机酷狗音乐概念版扫码确认，即可联网查看自建和收藏的歌单。登录凭证由 Android 系统密钥库加密保存在本机，可在歌单页退出登录。

下载平台可在设置页或歌单详情中切换，默认使用「酷狗私人云盘」，也可选择「洛雪音源」。所选平台独立工作，不会自动切换到另一平台；酷狗平台通过当前账号按选定音质的文件哈希请求私人云盘地址，校验 MD5、音频格式和时长后写入。选择洛雪后，在「洛雪平台」中切换当前音源支持的酷狗、酷我、QQ 音乐或网易云音乐，默认优先酷狗，并单独记忆选择。跨平台会把歌名和歌手发送给目标曲库查询，核对歌名、歌手及可用的时长信息，匹配失败时不换平台。单曲和批量下载都会先跳过已有文件，开始写入后不会重复写入。

登录后，「我的云盘」与自建、收藏歌单一起显示。点开后才分页读取当前账号的云盘歌曲，默认仅用云盘下载。普通歌单仍按哈希查询下载地址。云盘使用非官方接口。不同版本、修改过标签的文件或转码结果可能无法匹配。此功能不会自动上传歌曲，也不能证明文件已在账号云盘列表内。

在「设置 → 音源 → 管理」中添加可信的洛雪 JS 脚本 HTTPS 链接。仅内置 [Hello World](https://github.com/pdone/lx-music-source/blob/2792bff97ef92fbc8239e1a46d782f71a646ed2e/helloworld/latest.js)，首次联网加载时校验 SHA-256。可启停、排序、设为默认或删除自定义音源。排在最前的已启用音源为默认源。洛雪下载失败时依次尝试支持同平台和音质的已启用音源，开始写入 U 盘后停止重试。升级后保留原有自定义链接。

「设置 → 歌词净化」默认开启，隐藏以作词、作曲、编曲、制作及录音等署名开头的行，清理无效字符。仅影响 LRC 显示，关闭即可恢复，不改写原文件。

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

调试包生成于 `build/app/outputs/flutter-apk/app-debug.apk`。

## 许可证

项目源码采用 [MIT 许可证](LICENSE)。第三方依赖遵循各自的许可证。

## Apple 芯片 Mac

Mac 版仅用于 Android 车机的可视化预览和开发调试。除模拟系统状态栏、导航栏及必要的平台系统接口外，两端使用相同的 UI 与交互。Mac 窗口保持 16:9 车机画面，上下栏为静态占位。音乐目录可以是本机文件夹或 U 盘。酷狗凭证保存在系统钥匙串。

使用 Apple 芯片 Mac、Xcode 和 Flutter 3.38.9，在仓库根目录运行 `tool/build_macos.sh`。脚本产出 `build/macos/artifacts/DiPlayer-macOS-arm64.zip`，内含 `DiPlayer.app`。直接构建的包适合本机测试。日常开发可运行 `script/build_and_run.sh` 构建并打开应用。

推送到 `main` 会运行静态分析和测试。在 Actions 中手动运行 [DiPlayer Verified Release](https://github.com/iPotatow/DiPlayer/actions/workflows/flutter-android.yml)，选择 `main` 并填写发布说明。工作流按 `pubspec.yaml` 的版本准备 GitHub Release 草稿，附上已签名的 Android ARM64 APK、macOS ARM64 ZIP 和 SHA-256 校验文件。工作流会上传并验证公开更新的元数据与完整安装包，随后发布对应的 `vX.Y.Z` 标签及 Release。遇到临时发布错误时，请在同一次运行中重试失败的作业，以复用原安装包。Android 签名使用 `DIPLAYER_KEYSTORE_BASE64`、`DIPLAYER_STORE_PASSWORD` 和 `DIPLAYER_KEY_PASSWORD`。

用于公开分发的 Mac 安装器由 `tool/package_macos.sh` 签名并公证。构建机需要 Developer ID Application 和 Developer ID Installer 证书，以及 notarytool 凭证。工作流读取 `MACOS_IDENTITIES_P12`、`MACOS_P12_PASSWORD`、`MACOS_NOTARY_APPLE_ID`、`MACOS_NOTARY_PASSWORD` 密钥，以及 `MACOS_APPLICATION_IDENTITY`、`MACOS_INSTALLER_IDENTITY`、`MACOS_NOTARY_TEAM_ID` 变量。签名配置齐备时，同一次构建会附带已公证的 `.pkg`。

Mac 检查更新使用独立的 `/macos/latest.json` 路由。启用前需部署本仓库的更新 Worker。每次正式发布必须同步 Android APK 及可用的公证 Mac 安装器，并验证公开更新元数据与安装包完整下载；验证失败则工作流失败。Mac 更新下载完成后由系统安装器确认。
