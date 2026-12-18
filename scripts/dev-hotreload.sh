#!/usr/bin/env bash
# 本地热更新开发启动脚本：通过 xcodebuild（Debug + EMIT_FRONTEND_COMMAND_LINES=YES + -interposable）
# 组装无沙盒调试包 Rinse-Dev.app，接入 InjectionLite 实时监听 Swift 源码改动并热注入。
#
# 用法：scripts/dev-hotreload.sh [--build-only] [额外传给 Rinse 的参数]
# 提示：开启后直接修改并保存 apps/macos/Sources/ 下的视图文件，窗口约 1–2 秒内原地刷新。
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
PACKAGE="$ROOT/apps/macos"
DERIVED="$PACKAGE/.build/xcode-dev"
DEV_APP="$PACKAGE/build/Rinse-Dev.app"

BUILD_ONLY=0
if [[ "${1:-}" == "--build-only" ]]; then
    BUILD_ONLY=1
    shift
fi

resolve_app_version() {
    if [[ -n "${RINSE_VERSION:-}" ]]; then
        printf '%s\n' "${RINSE_VERSION#v}"
        return
    fi
    local tag
    tag="$(git describe --tags --abbrev=0 2>/dev/null || true)"
    if [[ -n "$tag" ]]; then
        printf '%s\n' "${tag#v}"
        return
    fi
    /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PACKAGE/Resources/Info.plist"
}

LOGS_DIR="$DERIVED/Logs/Build"
BASELINE_LOG="$LOGS_DIR/rinse-baseline.xcactivitylog"
BASELINE_STAMP="$LOGS_DIR/.rinse-baseline.stamp"

# 校验永久基线构建日志是否覆盖当前全部 Swift 源文件，防止 Xcode 清理旧日志后未改动文件失联。
baseline_covers_all_sources() {
    local index_file
    index_file="$(mktemp)"
    if ! /usr/bin/gunzip -c "$BASELINE_LOG" 2>/dev/null |
        /usr/bin/tr '\r' '\n' |
        /usr/bin/grep -v builtin-ScanDependencies |
        /usr/bin/grep -v 'llvmcas://' |
        /usr/bin/grep -F ' -primary-file ' >"$index_file"; then
        rm -f "$index_file"
        return 1
    fi

    local missing=0
    while IFS= read -r -d '' src; do
        local escaped="${src// /\\ }"
        if ! /usr/bin/grep -qF " -primary-file $escaped " "$index_file"; then
            missing=1
            break
        fi
    done < <(find "$PACKAGE/Sources" -type f -name '*.swift' -print0)

    rm -f "$index_file"
    return "$missing"
}

echo "== 1/3 构建 Rust FFI 静态库（debug）=="
cargo build -p rinse-ffi

echo "== 2/3 通过 xcodebuild 构建可热更 Debug 版本 =="
NEED_BASELINE=0
if [[ ! -f "$BASELINE_LOG" || ! -f "$BASELINE_STAMP" || "$PACKAGE/Package.swift" -nt "$BASELINE_STAMP" ]]; then
    NEED_BASELINE=1
elif ! baseline_covers_all_sources; then
    NEED_BASELINE=1
fi

if [[ "$NEED_BASELINE" -eq 1 ]]; then
    echo "   正在重建全量基线编译日志（捕获全部源文件前端编译命令）…"
    find "$PACKAGE/Sources" -type f -name '*.swift' -exec touch -c {} +
fi

export RINSE_HOT_RELOAD=1
(
    cd "$PACKAGE"
    xcodebuild \
        -scheme Rinse \
        -destination 'platform=macOS' \
        -configuration Debug \
        -derivedDataPath "$DERIVED" \
        EMIT_FRONTEND_COMMAND_LINES=YES \
        build
)

BIN="$DERIVED/Build/Products/Debug/Rinse"
if [[ ! -x "$BIN" ]]; then
    echo "未找到 Debug 可执行产物：$BIN" >&2
    exit 1
fi

LATEST_LOG=""
while IFS= read -r candidate; do
    if [[ "$(basename "$candidate")" != "rinse-baseline.xcactivitylog" ]]; then
        LATEST_LOG="$candidate"
        break
    fi
done < <(ls -t "$LOGS_DIR"/*.xcactivitylog 2>/dev/null || true)

if [[ -z "$LATEST_LOG" ]]; then
    echo "未找到构建日志（$LOGS_DIR/*.xcactivitylog），无法启用热更新。" >&2
    exit 1
fi

if [[ "$NEED_BASELINE" -eq 1 ]]; then
    # 拷贝为非 Xcode 托管文件名并将时间戳回调到 2000-01-01，使其永久保底且不抢占最新增量日志优先级。
    cp "$LATEST_LOG" "$BASELINE_LOG"
    touch -t 200001010000 "$BASELINE_LOG"
    : >"$BASELINE_STAMP"
fi

echo "== 3/3 组装开发调试包（无 Hardened Runtime，支持热注入）=="
rm -rf "$DEV_APP"
mkdir -p "$DEV_APP/Contents/MacOS" "$DEV_APP/Contents/Resources"
cp "$BIN" "$DEV_APP/Contents/MacOS/Rinse"
cp "$PACKAGE/Resources/Info.plist" "$DEV_APP/Contents/Info.plist"
APP_VERSION="$(resolve_app_version)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "$DEV_APP/Contents/Info.plist"
cp "$PACKAGE/Resources/AppIcon.icns" "$DEV_APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$DEV_APP"

echo
echo "已就绪：$DEV_APP"
echo "构建日志：$LATEST_LOG"

if [[ "$BUILD_ONLY" -eq 1 ]]; then
    exit 0
fi

echo "正在启动 Rinse（保存 apps/macos/Sources 下任意 Swift 文件即可热更新；按 Ctrl+C 退出）..."
WARMUP_DIR="$DERIVED/.hotreload-warmup"
mkdir -p "$WARMUP_DIR"
: >"$WARMUP_DIR/ping"
# InjectionLite 首个 FSEvent 仅用于校准回溯基准事件号；1.5 秒后触发一次无害心跳确保首次源码保存即刻热更。
(
    sleep 1.5
    printf 'ready\n' >"$WARMUP_DIR/ping"
) >/dev/null 2>&1 </dev/null &

INJECTION_PROJECT_ROOT="$PACKAGE/Sources,$WARMUP_DIR" \
    LLVM_PROFILE_FILE="/dev/null" \
    exec "$DEV_APP/Contents/MacOS/Rinse" \
    -HotReloadingBuildLogsDir "$LATEST_LOG" \
    "$@"
