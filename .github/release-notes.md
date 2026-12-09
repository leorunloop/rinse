# Rinse __TAG__

macOS 上先看清、再动手的清理与卸载工具。这个 Release 提供 **__ARCH__** 构建。

## 安装

1. 下载下面的 `Rinse-__TAG__-macos-__ARCH__.zip`，解压。
2. 把 `Rinse.app` 拖进 `/Applications`。
3. 首次打开：在 Finder 里 **右键 → 打开**；或在「系统设置 → 隐私与安全性」里点「仍要打开」。

**如果提示「Rinse 已损坏，无法打开」**：这是 macOS 对未经公证的下载文件的默认拦截，不是文件坏了。
执行一次即可：

```bash
xattr -dr com.apple.quarantine /Applications/Rinse.app
```

## 首次使用

- 到 **系统设置 → 隐私与安全性 → 完全磁盘访问** 勾选 Rinse，否则 `~/Library/Mail` 等目录读不到，
  界面会把可释放空间写成「至少约」。
- 概览页点 **开始扫描（⌘R）**；清理与卸载都是先列清单、再勾选、再二次确认。
- 所有删除都进系统废纸篓，结果页可以一键撤销。

## 说明

- 当前为 **ad-hoc 签名、未公证**，只提供 **__ARCH__** 架构；Intel Mac 请从源码构建。
- 不联网、不上传、没有遥测。
- 校验和见 `checksums.txt`：`shasum -a 256 -c checksums.txt`。

问题与建议：[Issues](https://github.com/leorunloop/rinse/issues)。
