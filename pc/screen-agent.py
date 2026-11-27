#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
screen-agent.py —— 自研最小屏幕 agent（第二阶段：屏幕通道）

只做四件事：截图、鼠标键盘、租约、操作日志。
- 只绑 127.0.0.1:18792，所有流量都在 SSH 反向隧道里走，加密靠隧道。
- 每个请求必须带 Authorization: Bearer <token> + X-Agent-Id 头。
- 执行任何动作前先读租约文件，非持有者直接拒绝，拒绝本身也记一条日志。
- 命令执行（POST /exec）默认关闭，配置文件里打开才启用；主命令通道是 SSH。
- 依赖：标准库 http.server + mss + pyautogui + Pillow。
- 运行环境：Windows 宿主机，Python 3.12+。mss / pyautogui 是 Windows 专属调用，
  在 Linux 上只能做语法检查，跑不起来——这是预期的。
"""

import base64
import io
import json
import os
import secrets
import subprocess
import sys
import threading
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# ---------------------------------------------------------------------------
# 路径与配置（全部相对本文件所在目录，即 C:\Users\<user>\muse-agent\）
# ---------------------------------------------------------------------------
BASE_DIR = Path(__file__).resolve().parent
CONFIG_FILE = BASE_DIR / "config.json"      # {"exec_enabled": false, "port": 18792}
TOKEN_FILE = BASE_DIR / "token.txt"         # 首次启动生成，只在控制台显示一次
OPS_LOG = BASE_DIR / "ops.jsonl"           # 操作日志，append-only，唯一事实来源
RUNS_DIR = BASE_DIR / "runs"               # 大输出落盘目录
LEASE_FILE = BASE_DIR / "lease.json"        # 租约文件
STATUS_FILE = BASE_DIR / "STATUS.md"        # 状态/交接文件
ENV_FILE = BASE_DIR / "env.json"            # 环境配置（detect-env.ps1 生成）

DEFAULT_PORT = 18792
LEASE_TTL_MINUTES = 30                      # 租约 TTL（分钟）
LOG_ROTATE_BYTES = 10 * 1024 * 1024         # ops.jsonl 轮转阈值 10MB
LOG_TAIL_DEFAULT = 50                       # /log/tail 默认返回行数
LOG_BODY_TAIL_CHARS = 2000                  # stdout/stderr 只取末尾 2000 字符

# 写日志用的锁：多线程同时写 ops.jsonl 时不互相踩
_log_lock = threading.Lock()


def now_iso():
    """当前时间，ISO 8601 带本地时区。"""
    return datetime.now().astimezone().isoformat(timespec="seconds")


# ---------------------------------------------------------------------------
# 配置与 token
# ---------------------------------------------------------------------------
def load_config():
    """读 config.json，不存在则生成默认配置（exec 默认关闭）。"""
    default = {"exec_enabled": False, "port": DEFAULT_PORT, "host": "127.0.0.1"}
    if not CONFIG_FILE.exists():
        CONFIG_FILE.write_text(json.dumps(default, indent=2, ensure_ascii=False),
                               encoding="utf-8")
        return default
    try:
        cfg = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError):
        return default
    return {**default, **cfg}


def get_or_create_token():
    """读 token.txt；不存在则生成 32+ 随机字符并保存。

    返回 (token, is_new)。新生成的 token 只在控制台显示一次，
    调用方负责把它转交给各 agent，绝不写进聊天记录或 Git。
    """
    if TOKEN_FILE.exists():
        return TOKEN_FILE.read_text(encoding="utf-8").strip(), False
    token = secrets.token_urlsafe(32)  # 约 43 个字符
    TOKEN_FILE.write_text(token, encoding="utf-8")
    return token, True


# ---------------------------------------------------------------------------
# 操作日志 ops.jsonl（字段：ts/agent/action/cmd/cwd/exit_code/
# summary/output_file/note；summary 必填一句话，不许只写 ok）
# ---------------------------------------------------------------------------
def _rotate_log_if_needed():
    """轮转检查：超过 10MB 或跨月时，把当前日志归档为 ops-YYYY-MM.jsonl。"""
    if not OPS_LOG.exists():
        return
    need = False
    if OPS_LOG.stat().st_size >= LOG_ROTATE_BYTES:
        need = True
    else:
        # 跨月轮转：看最后一行的 ts 月份
        try:
            with OPS_LOG.open("rb") as f:
                f.seek(max(0, OPS_LOG.stat().st_size - 4096))
                tail = f.read().decode("utf-8", errors="ignore").strip().splitlines()
            if tail:
                last_ts = json.loads(tail[-1]).get("ts", "")
                if last_ts[:7] != now_iso()[:7]:
                    need = True
        except (OSError, ValueError, json.JSONDecodeError):
            pass
    if not need:
        return
    month = now_iso()[:7]
    target = BASE_DIR / f"ops-{month}.jsonl"
    n = 1
    while target.exists():
        n += 1
        target = BASE_DIR / f"ops-{month}-{n}.jsonl"
    OPS_LOG.rename(target)  # 归档文件永久保留


def log_op(agent, action, summary, cmd=None, cwd=None, exit_code=None,
           output_file=None, note=None):
    """往 ops.jsonl 追加一行。summary 必填一句话，不许只写 ok。"""
    if not summary or summary.strip().lower() in ("ok", "ok。", "完成"):
        raise ValueError("summary 必须是一句话结果，不许只写 ok")
    _rotate_log_if_needed()
    record = {
        "ts": now_iso(),
        "agent": agent,
        "action": action,
        "cmd": cmd,
        "cwd": cwd,
        "exit_code": exit_code,
        "summary": summary,
        "output_file": output_file,
        "note": note,
    }
    line = json.dumps(record, ensure_ascii=False)
    with _log_lock:
        with OPS_LOG.open("a", encoding="utf-8") as f:
            f.write(line + "\n")


# ---------------------------------------------------------------------------
# 租约 lease.json（字段：holder/task/since/expires/heartbeat）
# 认领原子写入：写临时文件再改名；TTL 30 分钟；过期自动失效。
# ---------------------------------------------------------------------------
def read_lease():
    """读租约文件。不存在或损坏返回 None。过期的租约也返回内容，
    由调用方判断是否过期（过期 = 别的 agent 可以接管）。"""
    if not LEASE_FILE.exists():
        return None
    try:
        return json.loads(LEASE_FILE.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError):
        return None


def lease_is_valid(lease):
    """租约是否仍在有效期内。"""
    if not lease:
        return False
    try:
        expires = datetime.fromisoformat(lease["expires"])
    except (KeyError, ValueError):
        return False
    return datetime.now().astimezone() < expires


def check_lease(agent_id):
    """动作执行前的租约检查。

    返回 (ok, lease)：ok 为 True 表示该 agent 可以操作；
    否则返回当前租约内容，调用方把它原样告诉请求者
    （holder、expires、task，让对方知道被谁占到什么时候、干什么活）。
    """
    lease = read_lease()
    if not lease_is_valid(lease):
        return False, lease  # 无租约或已过期：必须先认领，不能直接操作
    if lease.get("holder") != agent_id:
        return False, lease
    return True, lease


def write_lease_atomic(lease):
    """原子写租约：先写临时文件，再改名覆盖，避免半截文件。"""
    tmp = LEASE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(lease, ensure_ascii=False, indent=2),
                   encoding="utf-8")
    os.replace(tmp, LEASE_FILE)


# ---------------------------------------------------------------------------
# 认证：Authorization: Bearer <token> + X-Agent-Id 头
# ---------------------------------------------------------------------------
class AuthError(Exception):
    """认证失败：token 不对或缺 X-Agent-Id。"""


def check_auth(handler, token):
    """校验请求头。成功返回 agent_id，失败抛 AuthError。"""
    auth = handler.headers.get("Authorization", "")
    if not auth.startswith("Bearer "):
        raise AuthError("缺少 Authorization: Bearer <token> 头")
    if auth[len("Bearer "):].strip() != token:
        raise AuthError("token 不正确")
    agent_id = handler.headers.get("X-Agent-Id", "").strip()
    if not agent_id:
        raise AuthError("缺少 X-Agent-Id 头")
    return agent_id


# ---------------------------------------------------------------------------
# HTTP 处理器
# ---------------------------------------------------------------------------
class AgentHandler(BaseHTTPRequestHandler):
    """屏幕 agent 的 HTTP 接口。只绑 127.0.0.1，全部请求都要过认证+租约。"""
    token = ""          # 启动时由 main() 注入
    config = {}         # 启动时由 main() 注入

    # -- 工具 ---------------------------------------------------------------
    def log_message(self, fmt, *args):
        # 不用默认的 stderr 访问日志，访问记录走 ops.jsonl
        pass

    def _send_json(self, status, obj):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _read_json_body(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0:
            return {}
        raw = self.rfile.read(length)
        try:
            return json.loads(raw.decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            return {}

    def _auth_or_401(self):
        """认证，失败直接回 401。成功返回 agent_id。"""
        try:
            return check_auth(self, self.token)
        except AuthError as e:
            self._send_json(401, {"ok": False, "error": str(e)})
            return None

    def _lease_or_403(self, agent_id):
        """租约检查，失败直接回 403（附 holder/expires/task）。成功返回租约。"""
        ok, lease = check_lease(agent_id)
        if ok:
            return lease
        info = {}
        if lease:
            info = {"holder": lease.get("holder"),
                    "expires": lease.get("expires"),
                    "task": lease.get("task")}
        # 拒绝本身也记一条日志
        log_op(agent_id, "lease_denied",
               "动作被拒绝：租约不在该 agent 手里",
               note=json.dumps(info, ensure_ascii=False))
        self._send_json(403, {"ok": False, "error": "lease_not_held",
                              "lease": info})
        return None

    # -- GET ----------------------------------------------------------------
    def do_GET(self):
        if self.path == "/status":
            self._handle_status()
        elif self.path == "/screenshot":
            self._handle_screenshot()
        elif self.path == "/lease/status":
            self._handle_lease_status()
        elif self.path == "/log/tail":
            self._handle_log_tail()
        else:
            self._send_json(404, {"ok": False, "error": "unknown_path"})

    def _handle_status(self):
        """GET /status：环境摘要 + 租约状态。读操作，不需要租约。"""
        agent_id = self._auth_or_401()
        if agent_id is None:
            return
        env = {}
        if ENV_FILE.exists():
            try:
                env = json.loads(ENV_FILE.read_text(encoding="utf-8"))
            except (json.JSONDecodeError, OSError):
                env = {}
        lease = read_lease()
        self._send_json(200, {
            "ok": True,
            "env": env,
            "lease": {
                "holder": lease.get("holder") if lease else None,
                "task": lease.get("task") if lease else None,
                "expires": lease.get("expires") if lease else None,
                "valid": lease_is_valid(lease),
            },
            "exec_enabled": bool(self.config.get("exec_enabled", False)),
        })

    def _handle_screenshot(self):
        """GET /screenshot：截取主显示器，返回 Base64 JPEG。"""
        agent_id = self._auth_or_401()
        if agent_id is None:
            return
        if self._lease_or_403(agent_id) is None:
            return
        try:
            # Windows 专属：mss 抓屏 + Pillow 转 JPEG（Linux 上跑不了，仅语法检查）
            import mss
            from PIL import Image
            with mss.mss() as sct:
                shot = sct.grab(sct.monitors[1])  # 主显示器
                img = Image.frombytes("RGB", shot.size, shot.bgra, "raw", "BGRX")
            buf = io.BytesIO()
            img.save(buf, format="JPEG", quality=85)
            data = buf.getvalue()
            log_op(agent_id, "screenshot",
                   f"截屏 {img.width}x{img.height}，{len(data)} 字节")
            self._send_json(200, {
                "ok": True,
                "width": img.width, "height": img.height,
                "bytes": len(data),
                "image_b64": base64.b64encode(data).decode("ascii"),
            })
        except Exception as e:  # noqa: BLE001 —— 抓屏失败要回给调用方，别崩进程
            log_op(agent_id, "screenshot",
                   f"截屏失败：{e}", note="screenshot_error")
            self._send_json(500, {"ok": False, "error": f"screenshot_failed: {e}"})

    def _handle_lease_status(self):
        """GET /lease/status：当前租约内容。读操作，不需要租约。"""
        agent_id = self._auth_or_401()
        if agent_id is None:
            return
        lease = read_lease()
        self._send_json(200, {"ok": True, "lease": lease,
                              "valid": lease_is_valid(lease)})

    def _handle_log_tail(self):
        """GET /log/tail：ops.jsonl 最后 N 行（默认 50，?n= 可改）。读操作。"""
        agent_id = self._auth_or_401()
        if agent_id is None:
            return
        try:
            n = int(self.path.split("n=")[1].split("&")[0]) \
                if "n=" in self.path else LOG_TAIL_DEFAULT
        except (ValueError, IndexError):
            n = LOG_TAIL_DEFAULT
        n = max(1, min(n, 500))
        lines = []
        if OPS_LOG.exists():
            text = OPS_LOG.read_text(encoding="utf-8", errors="ignore")
            lines = [json.loads(x) for x in text.strip().splitlines()[-n:]
                     if x.strip()]
        self._send_json(200, {"ok": True, "lines": lines})

    # -- 键鼠动作 ------------------------------------------------------------
    def _active_window_title(self):
        """当前活动窗口标题（拿不到就返回空串，不报错）。"""
        try:
            import pyautogui
            win = pyautogui.getActiveWindow()  # Windows 专属调用
            return win.title if win else ""
        except Exception:  # noqa: BLE001 —— 拿不到标题不影响主动作
            return ""

    def _handle_mouse(self, action, body):
        agent_id = self._auth_or_401()
        if agent_id is None:
            return
        if self._lease_or_403(agent_id) is None:
            return
        try:
            import pyautogui  # Windows 专属调用
            x = int(body.get("x", 0))
            y = int(body.get("y", 0))
            if action == "move":
                pyautogui.moveTo(x, y, duration=0.2)
                summary = f"鼠标移到 ({x}, {y})"
            elif action == "click":
                button = body.get("button", "left")
                pyautogui.click(x, y, button=button)
                summary = f"鼠标在 ({x}, {y}) 点了{button}键"
            elif action == "drag":
                pyautogui.dragTo(int(body["x2"]), int(body["y2"]),
                                 duration=0.5, button=body.get("button", "left"))
                summary = f"鼠标从 ({x}, {y}) 拖到 ({body['x2']}, {body['y2']})"
            elif action == "scroll":
                pyautogui.scroll(int(body.get("clicks", -3)), x=x, y=y)
                summary = f"鼠标在 ({x}, {y}) 滚动 {body.get('clicks', -3)} 格"
            else:
                self._send_json(404, {"ok": False, "error": "unknown_mouse_action"})
                return
            log_op(agent_id, f"mouse_{action}", summary)
            self._send_json(200, {"ok": True, "summary": summary})
        except Exception as e:  # noqa: BLE001 —— 动作失败要回给调用方
            log_op(agent_id, f"mouse_{action}", f"鼠标动作失败：{e}")
            self._send_json(500, {"ok": False, "error": str(e)})

    def _handle_keyboard(self, action, body):
        agent_id = self._auth_or_401()
        if agent_id is None:
            return
        if self._lease_or_403(agent_id) is None:
            return
        try:
            import pyautogui  # Windows 专属调用
            title = self._active_window_title()
            if action == "type":
                text = body.get("text", "")
                sensitive = bool(body.get("sensitive", False))
                # 敏感文本（密码类）只打字，日志里只记“已输入密码”，绝不记原文
                pyautogui.typewrite(text, interval=0.02)
                if sensitive:
                    summary = "已输入密码（内容不记录）"
                else:
                    shown = text if len(text) <= 80 else text[:80] + "…"
                    summary = f"在窗口“{title}”输入了文本：{shown}"
                log_op(agent_id, "keyboard_type", summary)
                self._send_json(200, {"ok": True, "summary": summary})
            elif action == "key":
                key = body.get("key", "")
                pyautogui.press(key)
                summary = f"按下了 {key} 键（窗口“{title}”）"
                log_op(agent_id, "keyboard_key", summary)
                self._send_json(200, {"ok": True, "summary": summary})
            elif action == "hotkey":
                keys = body.get("keys", [])
                pyautogui.hotkey(*keys)
                summary = f"按下了组合键 {'+'.join(keys)}（窗口“{title}”）"
                log_op(agent_id, "keyboard_hotkey", summary)
                self._send_json(200, {"ok": True, "summary": summary})
            else:
                self._send_json(404, {"ok": False, "error": "unknown_keyboard_action"})
        except Exception as e:  # noqa: BLE001 —— 动作失败要回给调用方
            log_op(agent_id, f"keyboard_{action}", f"键盘动作失败：{e}")
            self._send_json(500, {"ok": False, "error": str(e)})

    # -- POST ---------------------------------------------------------------
    def do_POST(self):
        if self.path.startswith("/mouse/"):
            self._handle_mouse(self.path[len("/mouse/"):], self._read_json_body())
        elif self.path.startswith("/keyboard/"):
            self._handle_keyboard(self.path[len("/keyboard/"):],
                                 self._read_json_body())
        elif self.path.startswith("/lease/"):
            self._handle_lease(self.path[len("/lease/"):], self._read_json_body())
        elif self.path == "/exec":
            self._handle_exec(self._read_json_body())
        else:
            self._send_json(404, {"ok": False, "error": "unknown_path"})

    # -- 租约端点 ------------------------------------------------------------
    def _handle_lease(self, action, body):
        agent_id = self._auth_or_401()
        if agent_id is None:
            return
        now = datetime.now().astimezone()
        expires = now + timedelta(minutes=LEASE_TTL_MINUTES)

        if action == "claim":
            task = body.get("task", "")
            lease = read_lease()
            if lease_is_valid(lease):
                # 已被别人持有：明确拒绝，告诉对方 holder、过期时间、任务名
                self._send_json(409, {
                    "ok": False, "error": "lease_held",
                    "holder": lease.get("holder"),
                    "expires": lease.get("expires"),
                    "task": lease.get("task")})
                log_op(agent_id, "lease_claim_denied",
                       f"认领被拒：租约已被 {lease.get('holder')} 持有到 "
                       f"{lease.get('expires')}",
                       note=f"任务：{task}")
                return
            new_lease = {"holder": agent_id, "task": task,
                         "since": now.isoformat(timespec="seconds"),
                         "expires": expires.isoformat(timespec="seconds"),
                         "heartbeat": now.isoformat(timespec="seconds")}
            write_lease_atomic(new_lease)
            log_op(agent_id, "lease_claim",
                   f"{agent_id} 认领租约，任务：{task}，到 "
                   f"{expires.strftime('%H:%M')} 过期")
            self._send_json(200, {"ok": True, "lease": new_lease})

        elif action == "renew":
            lease = read_lease()
            if not lease_is_valid(lease) or lease.get("holder") != agent_id:
                self._send_json(403, {"ok": False, "error": "lease_not_held"})
                return
            lease["expires"] = expires.isoformat(timespec="seconds")
            lease["heartbeat"] = now.isoformat(timespec="seconds")
            write_lease_atomic(lease)
            log_op(agent_id, "lease_renew",
                   f"{agent_id} 续租到 {expires.strftime('%H:%M')}")
            self._send_json(200, {"ok": True, "lease": lease})

        elif action == "release":
            # 释放前必须先更新 STATUS.md：调用方传 status_updated=true 确认
            if not body.get("status_updated"):
                self._send_json(400, {
                    "ok": False,
                    "error": "status_not_updated",
                    "hint": "释放租约前必须先更新 STATUS.md，"
                            "再传 {\"status_updated\": true} 确认"})
                return
            lease = read_lease()
            if not lease_is_valid(lease) or lease.get("holder") != agent_id:
                self._send_json(403, {"ok": False, "error": "lease_not_held"})
                return
            if LEASE_FILE.exists():
                LEASE_FILE.unlink()
            log_op(agent_id, "lease_release",
                   f"{agent_id} 释放租约（STATUS.md 已更新），"
                   f"原任务：{lease.get('task')}")
            self._send_json(200, {"ok": True, "summary": "租约已释放"})
        else:
            self._send_json(404, {"ok": False, "error": "unknown_lease_action"})

    # -- /exec（默认关闭） ----------------------------------------------------
    def _handle_exec(self, body):
        agent_id = self._auth_or_401()
        if agent_id is None:
            return
        if not self.config.get("exec_enabled", False):
            self._send_json(403, {
                "ok": False, "error": "exec_disabled",
                "hint": "POST /exec 默认关闭；主命令通道是 SSH + agent-run.ps1"})
            return
        if self._lease_or_403(agent_id) is None:
            return
        cmd = body.get("cmd", "")
        cwd = body.get("cwd") or self._project_root()
        log_op(agent_id, "exec_start", f"开始执行命令：{cmd}", cmd=cmd, cwd=cwd)
        try:
            proc = subprocess.run(cmd, shell=True, cwd=cwd, capture_output=True,
                                  text=True, timeout=3600)
            out = (proc.stdout or "") + (proc.stderr or "")
            tail = out[-LOG_BODY_TAIL_CHARS:] if out else ""
            RUNS_DIR.mkdir(exist_ok=True)
            stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
            out_file = RUNS_DIR / f"{stamp}-{agent_id}-exec.log"
            out_file.write_text(out, encoding="utf-8", errors="replace")
            summary = (f"命令执行结束，退出码 {proc.returncode}，"
                       f"输出末尾：{tail.strip().splitlines()[-1] if tail.strip() else '（无输出）'}")
            log_op(agent_id, "exec", summary, cmd=cmd, cwd=cwd,
                   exit_code=proc.returncode,
                   output_file=str(out_file.relative_to(BASE_DIR)))
            self._send_json(200, {"ok": True, "exit_code": proc.returncode,
                                  "summary": summary,
                                  "output_tail": tail})
        except Exception as e:  # noqa: BLE001 —— 执行失败也要记日志再回
            log_op(agent_id, "exec", f"命令执行失败：{e}", cmd=cmd, cwd=cwd)
            self._send_json(500, {"ok": False, "error": str(e)})

    def _project_root(self):
        """env.json 里的 project_root；没有就用 agent 目录。"""
        if ENV_FILE.exists():
            try:
                return json.loads(ENV_FILE.read_text(encoding="utf-8")) \
                    .get("project_root") or str(BASE_DIR)
            except (json.JSONDecodeError, OSError):
                pass
        return str(BASE_DIR)


# ---------------------------------------------------------------------------
# 启动
# ---------------------------------------------------------------------------
def main():
    config = load_config()
    token, is_new = get_or_create_token()
    AgentHandler.token = token
    AgentHandler.config = config
    host = config.get("host", "127.0.0.1")
    port = int(config.get("port", DEFAULT_PORT))
    server = ThreadingHTTPServer((host, port), AgentHandler)
    print(f"[screen-agent] 监听 {host}:{port}（只绑本机，不对外）")
    print(f"[screen-agent] exec_enabled={config.get('exec_enabled', False)}")
    print(f"[screen-agent] 操作日志：{OPS_LOG}")
    print(f"[screen-agent] 租约 TTL：{LEASE_TTL_MINUTES} 分钟")
    if is_new:
        print("=" * 60)
        print("[screen-agent] 首次启动，已生成屏幕 agent token（只显示这一次）：")
        print(f"[screen-agent] {token}")
        print("[screen-agent] 请把它转交给各 agent；不要写进聊天记录或 Git，")
        print("[screen-agent] 定期轮换（删掉 token.txt 再重启即重新生成）。")
        print("=" * 60)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[screen-agent] 已停止。")


if __name__ == "__main__":
    main()
