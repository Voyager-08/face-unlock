"""统一的路径解析（全项目唯一一份路径定义）。

约定：
- 程序根目录 ROOT = 本文件上一级目录。开发时是仓库根目录，安装后是安装目录（{app}）。
- 可写数据统一放在 ROOT\\data 与 ROOT\\logs，安装包会给这两个目录授予普通用户写权限。
- 需要时可用环境变量 FACEUNLOCK_HOME 覆盖根目录（测试用）。

任何模块都不要再用 __file__ 自己算路径，统一从这里取。
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

APP_DIR = Path(__file__).resolve().parent
ROOT = Path(os.environ.get("FACEUNLOCK_HOME") or APP_DIR.parent).resolve()

DATA_DIR = ROOT / "data"
LOG_DIR = ROOT / "logs"
MODELS_DIR = ROOT / "models"
SCRIPTS_DIR = ROOT / "scripts"

MODEL_PATH = MODELS_DIR / "face_landmarker.task"
TEMPLATE_PATH = DATA_DIR / "face_template.json"
SETTINGS_PATH = DATA_DIR / "settings.json"
CREDENTIAL_PATH = DATA_DIR / "credential.json"
STATE_PATH = LOG_DIR / "state.json"
WORKER_PID_FILE = LOG_DIR / "worker.pid"

AGENT_SCRIPT = APP_DIR / "agent.py"
WORKER_SCRIPT = APP_DIR / "worker.py"
STATUS_UI_SCRIPT = APP_DIR / "status_ui.py"
ENROLL_SCRIPT = APP_DIR / "enroll.py"
VERIFY_SCRIPT = APP_DIR / "verify.py"
SETUP_CREDENTIAL_SCRIPT = SCRIPTS_DIR / "setup_credential.ps1"


def _python(exe_name: str) -> Path:
    """取当前解释器同目录下的 python / pythonw，取不到就退回当前解释器。"""
    current = Path(sys.executable)
    candidate = current.with_name(exe_name)
    return candidate if candidate.exists() else current


PYTHONW = _python("pythonw.exe")
PYTHON = _python("python.exe")


def ensure_dirs() -> None:
    for d in (DATA_DIR, LOG_DIR):
        d.mkdir(parents=True, exist_ok=True)
