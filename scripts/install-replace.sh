#!/bin/bash
# Template for a self-contained local installer. See make-local-installer.sh.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
payload_sha256=UNPACKAGED
installer="${BASH_SOURCE[0]}"

fail() { echo "安装停止。$*" >&2; exit 1; }

verify_app() {
    local app="$1" plist="$1/Contents/Info.plist"
    [[ -d "$app" && ! -L "$app" && ! -L "$app/Contents" && ! -L "$plist" &&
       ! -L "$app/Contents/MacOS" && ! -L "$app/Contents/MacOS/OpenSketch" &&
       -x "$app/Contents/MacOS/OpenSketch" ]] || return 1
    [[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == org.opensketch.app &&
       "$(plutil -extract CFBundleExecutable raw "$plist")" == OpenSketch ]] || return 1
    codesign --verify --deep --strict "$app"
}

unpack_release() {
    local dir="$1" app="$1/OpenSketch.app"
    echo "正在检查本地安装包…"
    LC_ALL=C sed '1,/^# OPENSKETCH_PAYLOAD$/d' "$installer" | base64 -D >"$dir/local.zip" ||
        fail "无法解码安装包，SHA-256 校验未通过。"
    [[ "$(shasum -a 256 < "$dir/local.zip" | awk '{print $1}')" == "$payload_sha256" ]] ||
        fail "SHA-256 校验失败。请重新获取完整安装脚本。"
    ditto -x -k "$dir/local.zip" "$dir"
    verify_app "$app" || fail "应用标识或签名无效。"
    [[ "$(plutil -extract OpenSketchConfiguration raw "$app/Contents/Info.plist")" == release ]] ||
        fail "仅允许安装 Release 构建。"
    echo "OpenSketch $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") 校验通过。"
}

# Only address the exact installation, never a running development copy.
app_state() {
    osascript -l JavaScript - "$target" "$1" <<'JXA'
ObjC.import('AppKit')
function run(args) {
    const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier('org.opensketch.app')
    for (let i = 0; i < apps.count; ++i) {
        const app = apps.objectAtIndex(i)
        if (ObjC.unwrap(app.bundleURL.path) !== args[0]) continue
        if (args[1] === 'quit') app.terminate
        return 'running'
    }
    return 'stopped'
}
JXA
}

request_quit() {
    local state i
    state="$(app_state quit)" || return 1
    [[ "$state" == stopped ]] && return 0
    echo "请在 OpenSketch 中处理未保存的文档。取消退出或超时将保留旧版。"
    for ((i=0; i<60; i++)); do
        sleep 1
        state="$(app_state check)" || return 1
        [[ "$state" == stopped ]] && return 0
    done
    return 1
}

launch_app() {
    local i
    open "$target" || return 1
    for ((i=0; i<20; i++)); do
        sleep 0.5
        if [[ "$(app_state check)" == running ]]; then
            sleep 1
            [[ "$(app_state check)" == running ]] && return 0
        fi
    done
    return 1
}

install_release() (
    # Keep rollback state in this subshell. Bash 3.2 can unwind local
    # function bindings before invoking EXIT under bash -c.
    destination="$1" backups="$2" target="$1/OpenSketch.app"
    lock="$1/.OpenSketch.install.lock" stage="" backup="" committed=no replacing=no
    [[ -d "$destination" && -w "$destination" ]] || fail "请确认当前用户可以写入 ${destination}。"
    mkdir "$lock" || fail "无法创建安装锁。请检查目录权限或等待另一次安装结束。"
    # shellcheck disable=SC2329  # invoked by the EXIT trap
    cleanup() {
        local rc=$?
        trap - EXIT HUP INT TERM
        set +e
        if [[ "$committed" == no && "$replacing" == yes && -d "$stage/previous.app" ]]; then
            if [[ ! -e "$target" && ! -L "$target" ]]; then
                mv -n "$stage/previous.app" "$target"
            elif [[ ! -e "$stage/OpenSketch.app" && ! -L "$target" && "$(app_state check)" == stopped ]]; then
                mv -n "$target" "$stage/failed.app" && mv -n "$stage/previous.app" "$target"
            fi
            if [[ -d "$stage/previous.app" ]]; then
                echo "未能自动回滚。已保留旧版 $backup/OpenSketch.app 和暂存目录 $stage" >&2
                stage=""
            else
                echo "已恢复旧版 OpenSketch。" >&2
            fi
        fi
        [[ -z "$stage" ]] || rm -rf "$stage"
        rmdir "$lock"
        exit "$rc"
    }
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM
    stage="$(mktemp -d "$destination/.OpenSketch.XXXXXXXX")"
    unpack_release "$stage"
    if [[ -e "$target" || -L "$target" ]]; then
        verify_app "$target" || fail "同名项目不是可验证的 OpenSketch 应用，已保留原件。"
        if diff -qr "$stage/OpenSketch.app" "$target" >/dev/null; then
            echo "已安装相同构建，无需重复替换。"
            launch_app || fail "应用启动未确认。"
            exit 0
        fi
        request_quit || fail "无法确认旧版已退出，未替换应用。"
        mkdir -p "$backups"
        backup="$(mktemp -d "$backups/$(date +%Y%m%d-%H%M%S).XXXXXXXX")"
        ditto "$target" "$backup/OpenSketch.app"
        if ! verify_app "$backup/OpenSketch.app" || ! diff -qr "$target" "$backup/OpenSketch.app"; then
            fail "备份校验失败，未替换应用。"
        fi
        echo "已备份旧版至 $backup/OpenSketch.app"
        [[ "$(app_state check)" == stopped ]] || fail "旧版已重新启动，未替换应用。"
        replacing=yes
        mv -n "$target" "$stage/previous.app"
    fi
    [[ ! -e "$target" && ! -L "$target" ]] || fail "目标位置发生变化。"
    mv -n "$stage/OpenSketch.app" "$target"
    if [[ -e "$stage/OpenSketch.app" ]] || ! verify_app "$target"; then
        fail "安装后校验失败。"
    fi
    launch_app || fail "无法确认新版已正常启动。"
    committed=yes
    echo "安装完成，已启动 ${target}。"
    exit 0
)

if [[ "$installer" != "$0" ]]; then return 0; fi
[[ "$payload_sha256" =~ ^[0-9a-f]{64}$ ]] || fail "请使用打包生成的 Install-OpenSketch.command。"
if [[ $# == 1 && "$1" == --check ]]; then
    stage="$(mktemp -d)"
    trap 'rm -rf "$stage"' EXIT
    unpack_release "$stage"
elif [[ $# == 0 ]]; then
    install_release /Applications "$HOME/Library/Application Support/OpenSketch/InstallBackups"
else
    fail "直接双击安装，或使用 --check 仅校验。"
fi
exit 0
