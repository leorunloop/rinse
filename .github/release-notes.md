# Rinse __TAG__

macOS 上先看清、再动手的清理、卸载与空间透视工具。这个 Release 提供 **__ARCH__** 构建。

## 安装

推荐任选其一：
- **DMG 安装**：下载 `Rinse-__TAG__-macos-__ARCH__.dmg`，双击打开并将 `Rinse.app` 拖入 `Applications`。
- **ZIP 安装**：下载 `Rinse-__TAG__-macos-__ARCH__.zip`，解压后将 `Rinse.app` 拖入 `/Applications`。

首次打开：在 Finder 里 **右键 → 打开**；或在「系统设置 → 隐私与安全性」里点「仍要打开」。

**如果提示「Rinse 已损坏，无法打开」**：这是 macOS 对未经公证的开源下载文件的默认拦截，不是文件坏了。执行一次解除隔离即可：

```bash
xattr -dr com.apple.quarantine /Applications/Rinse.app
```

## 核心能力与首次使用

- **独立权限引导**：首次打开如未授予完全磁盘访问权限，Rinse 会弹出透明说明页，点击直达系统设置，返回后自动复检；拒绝也能正常使用基础功能。
- **四段工作台**：概览（实时系统读数 + 内存软释放）、清理（规则分档 + 废纸篓可撤销 + 全局排除路径 + 离线复核）、卸载（彻底卸载 + 8 类孤立残留）、空间（目录透视 / 大文件 / 久未变动 / 安装包 / 重复文件 + APFS 本地快照只读透视）。
- **低功耗后台与菜单栏**：原生 `⌘,` 设置窗支持配置持久化与按需拉起式定时只读扫描（平时 0 内存常驻，绝不自动删文件）；关闭主窗口默认安静驻留菜单栏，0 Hz 休眠不空转。

## 说明

- 当前为 **ad-hoc 签名、未公证**，只提供 **__ARCH__** 架构；Intel Mac 请从源码构建。
- 不联网、不上传、没有遥测。
- 校验和见 `checksums.txt`：`shasum -a 256 -c checksums.txt`。

问题与建议：[Issues](https://github.com/leorunloop/rinse/issues)。
