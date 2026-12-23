import io
import json
import logging
import mimetypes
import os
import re
import sqlite3
import threading
import time
from contextlib import asynccontextmanager, contextmanager
from pathlib import Path
from typing import Literal, Optional, TypeVar
from urllib.parse import quote_plus

import docx
import httpx
import pymupdf
from dotenv import dotenv_values, load_dotenv
from fastapi import FastAPI, File, Form, HTTPException, Response, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from google import genai
from google.genai import types
from groq import Groq
from pydantic import BaseModel, Field

logger = logging.getLogger("glide_ai")
if not logger.handlers:
    logging.basicConfig(level=logging.INFO)

BASE_DIR = Path(__file__).resolve().parent
ENV_FILE = BASE_DIR / ".env"
load_dotenv(ENV_FILE, override=False)

DB_PATH = Path(os.getenv("DB_PATH", str(BASE_DIR / "glide_tasks.db"))).expanduser()
APP_NAME = "Glide AI"
GROQ_MODEL = os.getenv("GROQ_MODEL", "openai/gpt-oss-20b").strip() or "openai/gpt-oss-20b"
DEEPSEEK_MODEL = (
    os.getenv("DEEPSEEK_MODEL", "deepseek-flash").strip() or "deepseek-flash"
)
DEEPSEEK_BASE_URL = (
    os.getenv("DEEPSEEK_BASE_URL", "https://api.deepseek.com").strip().rstrip("/")
    or "https://api.deepseek.com"
)
GEMINI_MODEL = (
    os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite").strip()
    or "gemini-3.5-flash-lite"
)
_GEMINI_FALLBACK_MODELS = (
    "gemini-3.5-flash-lite",
    "gemini-3.6-flash",
    "gemini-3.8-flash",
)
MAX_DOC_CONTEXT_CHARS = 24000
MAX_DOCUMENT_BYTES = 20 * 1024 * 1024  # 20 MB
MAX_IMAGE_BYTES = 15 * 1024 * 1024  # 15 MB
MAX_TASK_TITLE_LENGTH = 200

_state_lock = threading.RLock()
_gemini_clients: dict[str, genai.Client] = {}
_groq_clients: dict[str, Groq] = {}
_deepseek_http_client = httpx.Client(timeout=10.0)
_gemini_model_cooldown_until: dict[str, float] = {}
# gemini-3.8-flash currently rejects thinking_level="minimal" with HTTP 400 on v1.
_gemini_thinking_unsupported: set[str] = {"gemini-3.8-flash"}
_provider_cooldown_until: dict[str, float] = {}

active_document: dict[str, Optional[str]] = {
    "name": None,
    "text": "",
}

PENDING_ACTION: Optional[dict] = None

_CONFIRM_PATTERN = re.compile(r"\b(?:yes|confirm|proceed|do it)\b", re.IGNORECASE)
_CANCEL_PATTERN = re.compile(
    r"\b(?:no|nope|cancel|stop|abort|don'?t|never mind|nevermind)\b",
    re.IGNORECASE,
)
_TASK_STOP_WORDS = {
    "task",
    "tasks",
    "the",
    "a",
    "an",
    "my",
    "please",
    "delete",
    "remove",
}

ModelT = TypeVar("ModelT", bound=BaseModel)


class AssistRequest(BaseModel):
    text: str = Field(..., min_length=1, description="User spoken or typed query.")
    provider: Optional[Literal["auto", "gemini", "deepseek", "groq"]] = Field(
        default="auto",
        description="Preferred AI provider: 'auto', 'gemini', 'deepseek', or 'groq'.",
    )
    language: Optional[str] = Field(
        default="auto",
        description="Preferred voice/response language: 'auto', 'en-US', or 'ml-IN'.",
    )


class CreateTaskRequest(BaseModel):
    title: str = Field(
        ...,
        min_length=1,
        max_length=MAX_TASK_TITLE_LENGTH,
        description="Short task title.",
    )


class AssistModelOutput(BaseModel):
    reply: str = Field(
        description="Concise spoken audio response with no markdown symbols."
    )
    intent: Literal[
        "add_task", "delete_task", "clear_completed", "device_action", "none"
    ] = Field(
        default="none",
        description="Detected user intent: 'add_task', 'delete_task', 'clear_completed', 'device_action', or 'none'.",
    )
    target_text: Optional[str] = Field(
        default=None,
        description="Task title for add_task, search text for delete_task, or optional argument for device_action; otherwise null.",
    )
    new_task: Optional[str] = Field(
        default=None,
        description="Optional short task title if the user asked to add or remember a task; otherwise null.",
    )
    action: Optional[str] = Field(
        default=None,
        description="Optional allowlisted preset action name when intent is 'device_action'.",
    )
    language: Optional[str] = Field(
        default=None,
        description="Detected reply language: 'ml-IN' or 'en-US'.",
    )


class CodeHelpRequest(BaseModel):
    question: str = Field(..., min_length=1, description="Debugging or code question.")
    code: Optional[str] = Field(
        default=None,
        description="Code snippet to inspect. Falls back to the active loaded document if empty.",
    )
    provider: Optional[Literal["auto", "gemini", "deepseek", "groq"]] = Field(
        default="auto",
        description="Preferred AI provider: 'auto', 'gemini', 'deepseek', or 'groq'.",
    )
    language: Optional[str] = Field(
        default="auto",
        description="Preferred voice/response language: 'auto', 'en-US', or 'ml-IN'.",
    )


class CodeHelpModelOutput(BaseModel):
    spoken_summary: str = Field(
        description=(
            "Plain spoken English with zero markdown symbols or raw punctuation dumps, "
            "structured strictly in 4 short spoken parts: Scope or File, Function, Issue, and Fix."
        )
    )
    code_fix: str = Field(
        default="",
        description="Clean corrected code snippet or empty string if no code change is needed.",
    )


@contextmanager
def get_db_connection():
    conn = sqlite3.connect(DB_PATH, timeout=10.0)
    conn.row_factory = sqlite3.Row
    try:
        conn.execute("PRAGMA busy_timeout = 5000;")
        yield conn
    finally:
        conn.close()


def init_db() -> None:
    with get_db_connection() as conn:
        conn.execute("PRAGMA journal_mode = WAL;")
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS tasks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                completed INTEGER NOT NULL DEFAULT 0,
                created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
            )
            """
        )
        conn.commit()


def row_to_task(row: sqlite3.Row) -> dict:
    return {
        "id": row["id"],
        "title": row["title"],
        "completed": bool(row["completed"]),
        "created_at": row["created_at"],
    }


def _get_task_counts() -> dict[str, int]:
    with get_db_connection() as conn:
        row = conn.execute(
            """
            SELECT
                COUNT(*) AS total,
                COALESCE(SUM(CASE WHEN completed = 1 THEN 1 ELSE 0 END), 0) AS completed
            FROM tasks
            """
        ).fetchone()
    total = int(row["total"]) if row else 0
    completed = int(row["completed"]) if row else 0
    return {
        "total": total,
        "active": max(0, total - completed),
        "completed": completed,
    }


def _get_active_document_snapshot() -> tuple[Optional[str], str]:
    with _state_lock:
        return active_document["name"], active_document["text"] or ""


def _set_active_document(name: Optional[str], text: str) -> None:
    with _state_lock:
        active_document["name"] = name
        active_document["text"] = text


def _get_pending_action() -> Optional[dict]:
    with _state_lock:
        return dict(PENDING_ACTION) if PENDING_ACTION is not None else None


def clean_for_speech(text: str) -> str:
    """Strip common markdown formatting so TTS reads cleanly."""
    cleaned = text.strip()
    cleaned = re.sub(r"```[\s\S]*?```", " ", cleaned)
    cleaned = re.sub(r"[`*_~#>|]", "", cleaned)
    cleaned = re.sub(r"^\s*[-+•]\s+", "", cleaned, flags=re.MULTILINE)
    cleaned = re.sub(r"^\s*\d+\.\s+", "", cleaned, flags=re.MULTILINE)
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    return cleaned


def clean_code_block(code_text: str) -> str:
    """Strip outer markdown code fences if a model accidentally wraps code_fix."""
    stripped = code_text.strip()
    if stripped.startswith("```"):
        stripped = re.sub(
            r"^```[\w.+-]*\s*|\s*```$", "", stripped, flags=re.DOTALL
        ).strip()
    return stripped


def detect_image_mime_type(
    image_bytes: bytes, filename: Optional[str], content_type: Optional[str]
) -> str:
    if (
        content_type
        and content_type != "application/octet-stream"
        and content_type.startswith("image/")
    ):
        return content_type

    if image_bytes.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if image_bytes.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if image_bytes.startswith((b"GIF87a", b"GIF89a")):
        return "image/gif"
    if (
        len(image_bytes) >= 12
        and image_bytes[:4] == b"RIFF"
        and image_bytes[8:12] == b"WEBP"
    ):
        return "image/webp"
    if image_bytes.startswith(b"BM"):
        return "image/bmp"
    if len(image_bytes) >= 12 and image_bytes[4:8] == b"ftyp":
        brand = image_bytes[8:12]
        if brand in (b"heic", b"heix", b"hevc", b"hevx", b"mif1", b"msf1"):
            return "image/heic"

    if filename:
        guessed, _ = mimetypes.guess_type(filename)
        if guessed and guessed.startswith("image/"):
            return guessed

    return "image/jpeg"


def extract_document_text(
    file_bytes: bytes, filename: str, content_type: Optional[str]
) -> str:
    ext = Path(filename).suffix.lower()

    if ext == ".pdf" or content_type == "application/pdf":
        try:
            with pymupdf.open(stream=file_bytes, filetype="pdf") as pdf_doc:
                pages = [page.get_text() for page in pdf_doc]
            return "\n".join(pages).strip()
        except Exception as exc:
            raise HTTPException(
                status_code=400,
                detail=f"Could not read that PDF file: {exc}",
            ) from exc

    if (
        ext == ".docx"
        or content_type
        == "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    ):
        try:
            word_doc = docx.Document(io.BytesIO(file_bytes))
            parts: list[str] = [
                p.text.strip() for p in word_doc.paragraphs if p.text.strip()
            ]
            for table in word_doc.tables:
                for row in table.rows:
                    row_text = " | ".join(
                        cell.text.strip() for cell in row.cells if cell.text.strip()
                    )
                    if row_text:
                        parts.append(row_text)
            return "\n".join(parts).strip()
        except Exception as exc:
            raise HTTPException(
                status_code=400,
                detail=f"Could not read that Word document: {exc}",
            ) from exc

    if ext == ".doc":
        raise HTTPException(
            status_code=400,
            detail="Legacy .doc files are not supported. Please upload a .docx, .pdf, or plain text file.",
        )

    if b"\x00" in file_bytes[:4096]:
        raise HTTPException(
            status_code=400,
            detail="Unsupported binary file format. Please upload a PDF, DOCX, or plain text or code file.",
        )

    try:
        return file_bytes.decode("utf-8").strip()
    except UnicodeDecodeError:
        return file_bytes.decode("latin-1", errors="replace").strip()


def _get_api_keys() -> tuple[str, str, str]:
    """Return (groq_key, gemini_key, deepseek_key), preferring env vars over .env."""
    file_values = dotenv_values(ENV_FILE) if ENV_FILE.is_file() else {}
    gemini_key = (
        os.getenv("GEMINI_API_KEY") or file_values.get("GEMINI_API_KEY") or ""
    ).strip()
    groq_key = (
        os.getenv("GROQ_API_KEY") or file_values.get("GROQ_API_KEY") or ""
    ).strip()
    deepseek_key = (
        os.getenv("DEEPSEEK_API_KEY") or file_values.get("DEEPSEEK_API_KEY") or ""
    ).strip()
    return groq_key, gemini_key, deepseek_key


def _extract_json_dict(raw_text: str) -> dict:
    cleaned = raw_text.strip()
    if cleaned.startswith("```"):
        cleaned = re.sub(
            r"^```(?:json)?\s*|\s*```$", "", cleaned, flags=re.DOTALL
        ).strip()
    parsed = json.loads(cleaned)
    if not isinstance(parsed, dict):
        raise ValueError("Model JSON output must be a JSON object.")
    return parsed


_ALLOWED_DEVICE_ACTIONS = frozenset(
    {
        "open_youtube",
        "open_maps",
        "open_whatsapp",
        "open_dialer",
        "open_sms",
        "open_gmail",
        "open_search",
        "open_spotify",
        "open_calendar",
        "open_camera_scene",
        "open_camera_ocr",
        "open_code_help",
        "open_tasks",
        "open_history",
        "open_settings",
        "switch_malayalam",
        "switch_english",
        "switch_theme",
        "stop_speaking",
    }
)

_ACTION_LABELS: dict[str, tuple[str, str]] = {
    "open_youtube": ("YouTube", "യൂട്യൂബ്"),
    "open_maps": ("Google Maps", "ഗൂഗിൾ മാപ്സ്"),
    "open_whatsapp": ("WhatsApp", "വാട്സാപ്പ്"),
    "open_dialer": ("Phone dialer", "ഫോൺ ഡയലർ"),
    "open_sms": ("Messages", "മെസ്സേജുകൾ"),
    "open_gmail": ("Gmail", "ജിമെയിൽ"),
    "open_search": ("Google Search", "ഗൂഗിൾ സെർച്ച്"),
    "open_spotify": ("Spotify", "സ്പോട്ടിഫൈ"),
    "open_calendar": ("Google Calendar", "ഗൂഗിൾ കലണ്ടർ"),
    "open_camera_scene": ("Scene camera", "സീൻ ക്യാമറ"),
    "open_camera_ocr": ("Read text camera", "ടെക്സ്റ്റ് വായിക്കാനുള്ള ക്യാമറ"),
    "open_code_help": ("Code Help", "കോഡ് ഹെൽപ്പ്"),
    "open_tasks": ("Tasks", "ടാസ്കുകൾ"),
    "open_history": ("History", "ഹിസ്റ്ററി"),
    "open_settings": ("Settings", "സെറ്റിംഗുകൾ"),
    "switch_malayalam": ("Malayalam voice", "മലയാളം വോയിസ്"),
    "switch_english": ("English voice", "ഇംഗ്ലീഷ് വോയിസ്"),
    "switch_theme": ("Theme", "തീം"),
    "stop_speaking": ("Stop speaking", "നിർത്തുന്നു"),
}


def _sanitize_phone_number(raw: Optional[str]) -> str:
    if not raw:
        return ""
    cleaned = re.sub(r"[^0-9+]", "", raw)
    if cleaned.startswith("+"):
        return "+" + cleaned[1:].replace("+", "")
    return cleaned.replace("+", "")


def _build_client_action(
    action: Optional[str], arg: Optional[str] = None, is_ml: bool = False
) -> Optional[dict]:
    name = (action or "").strip().lower()
    if name not in _ALLOWED_DEVICE_ACTIONS:
        return None

    clean_arg = clean_for_speech(arg)[:120].strip() if arg else ""
    url: Optional[str] = None
    out_arg: Optional[str] = clean_arg or None

    if name == "open_youtube":
        url = (
            f"https://www.youtube.com/results?search_query={quote_plus(clean_arg)}"
            if clean_arg
            else "https://www.youtube.com"
        )
    elif name == "open_maps":
        url = (
            f"https://www.google.com/maps/search/?api=1&query={quote_plus(clean_arg)}"
            if clean_arg
            else "https://www.google.com/maps"
        )
    elif name == "open_whatsapp":
        digits = re.sub(r"[^0-9]", "", clean_arg)
        url = f"https://wa.me/{digits}" if len(digits) >= 7 else "https://web.whatsapp.com"
        out_arg = digits if len(digits) >= 7 else None
    elif name == "open_dialer":
        phone = _sanitize_phone_number(clean_arg)
        url = f"tel:{phone}"
        out_arg = phone or None
    elif name == "open_sms":
        phone = _sanitize_phone_number(clean_arg)
        url = f"sms:{phone}"
        out_arg = phone or None
    elif name == "open_gmail":
        url = "https://mail.google.com"
    elif name == "open_search":
        if not clean_arg:
            return None
        url = f"https://www.google.com/search?q={quote_plus(clean_arg)}"
    elif name == "open_spotify":
        url = (
            f"https://open.spotify.com/search/{quote_plus(clean_arg)}"
            if clean_arg
            else "https://open.spotify.com"
        )
    elif name == "open_calendar":
        url = "https://calendar.google.com"
    elif name == "switch_theme":
        lowered = clean_arg.lower()
        if "graphite" in lowered or "dark" in lowered or "night" in lowered:
            out_arg = "graphite"
        elif "sand" in lowered or "warm" in lowered:
            out_arg = "sand"
        elif "ivory" in lowered or "light" in lowered:
            out_arg = "ivory"
        else:
            out_arg = None

    label_en, label_ml = _ACTION_LABELS[name]
    return {
        "type": name,
        "label": label_ml if is_ml else label_en,
        "url": url,
        "arg": out_arg,
    }


def _match_quick_device_action(
    user_text: str, is_ml: bool
) -> Optional[tuple[str, dict]]:
    raw = user_text.strip()
    lowered = re.sub(r"[.,!?]+$", "", raw.lower()).strip()

    def _pack(action: str, arg: Optional[str], en: str, ml: str):
        built = _build_client_action(action, arg, is_ml=is_ml)
        if not built:
            return None
        return (ml if is_ml else en), built

    # In-app Glide controls
    if re.search(
        r"^(?:open|switch to|change to|use|speak)\s+malayalam$|^malayalam\s+(?:mode|voice)$|മലയാളത്തിലേക്ക്\s*മാറ്റൂ|മലയാളം\s*(?:ഓൺ|ആക്കൂ)",
        lowered,
    ):
        return _pack(
            "switch_malayalam",
            None,
            "Switching to Malayalam voice.",
            "മലയാളം വോയിസിലേക്ക് മാറ്റുന്നു.",
        )
    if re.search(
        r"^(?:open|switch to|change to|use|speak)\s+english$|^english\s+(?:mode|voice)$|ഇംഗ്ലീഷിലേക്ക്\s*മാറ്റൂ|ഇംഗ്ലീഷ്\s*(?:ഓൺ|ആക്കൂ)",
        lowered,
    ):
        return _pack(
            "switch_english",
            None,
            "Switching to English voice.",
            "ഇംഗ്ലീഷ് വോയിസിലേക്ക് മാറ്റുന്നു.",
        )
    if re.search(r"^(?:dark mode|graphite theme|switch to dark|enable dark mode)$", lowered):
        return _pack("switch_theme", "graphite", "Switching to Graphite dark theme.", "ഡാർക്ക് തീമിലേക്ക് മാറ്റുന്നു.")
    if re.search(r"^(?:light mode|ivory theme|switch to light|enable light mode)$", lowered):
        return _pack("switch_theme", "ivory", "Switching to Ivory light theme.", "ലൈറ്റ് തീമിലേക്ക് മാറ്റുന്നു.")
    if re.search(r"^(?:sand theme|warm theme|switch to sand)$", lowered):
        return _pack("switch_theme", "sand", "Switching to Sand theme.", "സാൻഡ് തീമിലേക്ക് മാറ്റുന്നു.")
    if re.search(r"^(?:open|show|describe|scan)?\s*(?:the\s+)?(?:camera|scene)$|^what(?:'s| is) in front of me$|ക്യാമറ\s*തുറക്കൂ", lowered):
        return _pack("open_camera_scene", None, "Opening the camera.", "ക്യാമറ തുറക്കുന്നു.")
    if re.search(r"^(?:open\s+)?(?:read|scan)\s+text$|ടെക്സ്റ്റ്\s*വായിക്കൂ", lowered):
        return _pack("open_camera_ocr", None, "Opening text reader camera.", "ടെക്സ്റ്റ് വായിക്കാനുള്ള ക്യാമറ തുറക്കുന്നു.")
    if re.search(r"^(?:open|show)\s+(?:my\s+)?tasks?$|ടാസ്കുകൾ\s*(?:തുറക്കൂ|കാണിക്കൂ)", lowered):
        return _pack("open_tasks", None, "Opening your tasks.", "ടാസ്കുകൾ തുറക്കുന്നു.")
    if re.search(r"^(?:open|show)\s+(?:my\s+)?history$|ഹിസ്റ്ററി\s*തുറക്കൂ", lowered):
        return _pack("open_history", None, "Opening history.", "ഹിസ്റ്ററി തുറക്കുന്നു.")
    if re.search(r"^(?:open|show)\s+settings?$|സെറ്റിംഗുകൾ\s*തുറക്കൂ", lowered):
        return _pack("open_settings", None, "Opening settings.", "സെറ്റിംഗുകൾ തുറക്കുന്നു.")
    if re.search(r"^(?:open|show)\s+code\s+help$", lowered):
        return _pack("open_code_help", None, "Opening Code Help.", "കോഡ് ഹെൽപ്പ് തുറക്കുന്നു.")

    # External safe preset apps/links
    yt_search = re.match(
        r"^(?:play|search youtube for|youtube search|open youtube and search(?: for)?)\s+(.+?)(?:\s+on\s+youtube)?$",
        lowered,
    )
    if yt_search and (
        "youtube" in lowered
        or re.search(r"\b(?:song|songs|music|video|videos|track|playlist)\b", lowered)
    ):
        q = yt_search.group(1).strip()
        if q:
            return _pack("open_youtube", q, f"Opening YouTube for {q}.", f"{q} എന്നതിനായി യൂട്യൂബ് തുറക്കുന്നു.")
    if re.search(r"^(?:open|launch|go to)\s+youtube$|^youtube$|യൂട്യൂബ്\s*തുറക്കൂ", lowered):
        return _pack("open_youtube", None, "Opening YouTube.", "യൂട്യൂബ് തുറക്കുന്നു.")

    show_maps = re.match(
        r"^show\s+(.+?)\s+on\s+(?:google\s+)?maps$", lowered
    )
    if show_maps:
        q = show_maps.group(1).strip()
        if q:
            return _pack("open_maps", q, f"Opening Google Maps for {q}.", f"{q} എന്നതിനായി ഗൂഗിൾ മാപ്സ് തുറക്കുന്നു.")
    maps_q = re.match(
        r"^(?:open maps(?: for| to)?|navigate to|directions to)\s+(.+)$",
        lowered,
    )
    if maps_q:
        q = maps_q.group(1).strip()
        return _pack("open_maps", q, f"Opening Google Maps for {q}.", f"{q} എന്നതിനായി ഗൂഗിൾ മാപ്സ് തുറക്കുന്നു.")
    if re.search(r"^(?:open|launch)\s+(?:google\s+)?maps$|മാപ്സ്\s*തുറക്കൂ", lowered):
        return _pack("open_maps", None, "Opening Google Maps.", "ഗൂഗിൾ മാപ്സ് തുറക്കുന്നു.")

    if re.search(r"^(?:open|launch)\s+whatsapp$|^whatsapp$|വാട്സാപ്പ്\s*തുറക്കൂ", lowered):
        return _pack("open_whatsapp", None, "Opening WhatsApp.", "വാട്സാപ്പ് തുറക്കുന്നു.")
    if re.search(r"^(?:open|launch)\s+(?:gmail|email|mail)$", lowered):
        return _pack("open_gmail", None, "Opening Gmail.", "ജിമെയിൽ തുറക്കുന്നു.")
    if re.search(r"^(?:open|launch)\s+spotify$", lowered):
        return _pack("open_spotify", None, "Opening Spotify.", "സ്പോട്ടിഫൈ തുറക്കുന്നു.")
    if re.search(r"^(?:open|launch)\s+(?:google\s+)?calendar$", lowered):
        return _pack("open_calendar", None, "Opening Google Calendar.", "ഗൂഗിൾ കലണ്ടർ തുറക്കുന്നു.")

    dial_match = re.match(r"^(?:call|dial|phone)\s+([+0-9][0-9\s\-()+]{2,})$", raw.strip(), re.IGNORECASE)
    if dial_match:
        num = _sanitize_phone_number(dial_match.group(1))
        if len(re.sub(r"\D", "", num)) >= 3:
            return _pack("open_dialer", num, f"Opening dialer for {num}.", f"{num} എന്ന നമ്പർ ഡയൽ ചെയ്യുന്നു.")
    if re.search(r"^(?:open\s+)?(?:the\s+)?(?:phone\s+)?dialer$", lowered):
        return _pack("open_dialer", None, "Opening phone dialer.", "ഫോൺ ഡയലർ തുറക്കുന്നു.")

    search_match = re.match(
        r"^(?:search(?: google)? for|google)\s+(.+)$", raw.strip(), re.IGNORECASE
    )
    if search_match:
        q = search_match.group(1).strip()
        if q:
            return _pack("open_search", q, f"Searching Google for {q}.", f"{q} എന്ന് ഗൂഗിളിൽ തിരയുന്നു.")

    return None


def _parse_assist_output(raw_text: str) -> AssistModelOutput:
    data = _extract_json_dict(raw_text)
    reply = clean_for_speech(str(data.get("reply", "")))
    if not reply:
        raise ValueError("Model JSON returned an empty reply.")

    raw_intent = str(data.get("intent") or "none").strip().lower()
    if raw_intent not in (
        "add_task",
        "delete_task",
        "clear_completed",
        "device_action",
        "none",
    ):
        raw_intent = "none"

    def _clean_optional_str(value: object) -> Optional[str]:
        if value is None:
            return None
        text_val = clean_for_speech(str(value))
        if not text_val or text_val.lower() == "null":
            return None
        return text_val

    target_text = _clean_optional_str(data.get("target_text"))
    new_task = _clean_optional_str(data.get("new_task"))
    action = _clean_optional_str(data.get("action"))
    if action is not None:
        action = action.lower()
        if action not in _ALLOWED_DEVICE_ACTIONS:
            action = None
    if raw_intent == "device_action" and action is None:
        raw_intent = "none"
    if raw_intent == "none" and new_task is not None:
        raw_intent = "add_task"
        target_text = target_text or new_task
    elif raw_intent == "add_task":
        new_task = new_task or target_text
        target_text = target_text or new_task

    return AssistModelOutput(
        reply=reply,
        intent=raw_intent,  # type: ignore[arg-type]
        target_text=target_text,
        new_task=new_task,
        action=action,
    )


def _parse_code_help_output(raw_text: str) -> CodeHelpModelOutput:
    data = _extract_json_dict(raw_text)
    spoken_summary = clean_for_speech(str(data.get("spoken_summary", "")))
    if not spoken_summary:
        raise ValueError("Model JSON returned an empty spoken_summary.")

    raw_fix = data.get("code_fix")
    code_fix = clean_code_block(str(raw_fix)) if raw_fix is not None else ""
    if code_fix.lower() == "null":
        code_fix = ""
    return CodeHelpModelOutput(spoken_summary=spoken_summary, code_fix=code_fix)


def _safe_gemini_text(response) -> str:
    try:
        return (response.text or "").strip()
    except ValueError as exc:
        logger.warning("Gemini response text unavailable: %s", exc)
        return ""


def _get_groq_client(groq_key: str) -> Groq:
    with _state_lock:
        client = _groq_clients.get(groq_key)
        if client is None:
            client = Groq(api_key=groq_key, timeout=8.0, max_retries=0)
            _groq_clients[groq_key] = client
        return client


def _get_gemini_client(gemini_key: str) -> genai.Client:
    with _state_lock:
        client = _gemini_clients.get(gemini_key)
        if client is None:
            client = genai.Client(
                api_key=gemini_key,
                http_options=types.HttpOptions(
                    timeout=10000,
                    retry_options=types.HttpRetryOptions(attempts=1),
                ),
            )
            _gemini_clients[gemini_key] = client
        return client


def _fast_thinking_config(model_name: str) -> Optional[types.ThinkingConfig]:
    name = model_name.lower()
    if "gemini-3" in name:
        return types.ThinkingConfig(thinking_level="minimal")
    if "gemini-2.5" in name:
        return types.ThinkingConfig(thinking_budget=0)
    return None


def _is_non_retryable_error(exc: Exception) -> bool:
    msg = str(exc).lower()
    return any(
        token in msg
        for token in (
            "timeout",
            "timed out",
            "401",
            "402",
            "403",
            "429",
            "quota",
            "insufficient balance",
            "insufficient_balance",
            "unauthorized",
            "api key",
        )
    )


def _is_cooled_down(table: dict[str, float], key: str) -> bool:
    with _state_lock:
        return table.get(key, 0.0) > time.monotonic()


def _set_cooldown(table: dict[str, float], key: str, seconds: float) -> None:
    if seconds <= 0:
        return
    with _state_lock:
        table[key] = time.monotonic() + seconds


def _parse_retry_delay_seconds(msg: str, default: float = 120.0) -> float:
    match = re.search(r"retrydelay['\"]?\s*[:=]\s*['\"]?(\d+(?:\.\d+)?)s", msg)
    if not match:
        match = re.search(r"retry in\s+(\d+(?:\.\d+)?)s", msg)
    if not match:
        return default
    return max(30.0, min(900.0, float(match.group(1))))


def _provider_cooldown_seconds(exc: Exception) -> float:
    msg = str(exc).lower()
    if "402" in msg or "insufficient balance" in msg or "insufficient_balance" in msg:
        return 300.0
    if "401" in msg or "403" in msg or "api key" in msg or "unauthorized" in msg:
        return 180.0
    if "429" in msg or "quota" in msg or "resource_exhausted" in msg:
        return _parse_retry_delay_seconds(msg, 120.0)
    return 0.0


def _call_groq_json(
    system_prompt: str,
    user_prompt: str,
    groq_key: str,
    parser,
    temperature: float = 0.3,
    max_tokens: int = 240,
):
    client = _get_groq_client(groq_key)
    completion = client.chat.completions.create(
        model=GROQ_MODEL,
        messages=[
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        response_format={"type": "json_object"},
        temperature=temperature,
        max_tokens=max_tokens,
    )
    content = completion.choices[0].message.content or ""
    return parser(content)


def _candidate_gemini_models() -> list[str]:
    ordered: list[str] = [GEMINI_MODEL]
    for candidate in _GEMINI_FALLBACK_MODELS:
        if candidate not in ordered:
            ordered.append(candidate)
    return ordered


def _generate_gemini_content(
    gemini_key: str,
    contents,
    config: types.GenerateContentConfig,
    *,
    fast_thinking: bool = False,
):
    client = _get_gemini_client(gemini_key)
    all_candidates = _candidate_gemini_models()
    candidates = [
        m for m in all_candidates if not _is_cooled_down(_gemini_model_cooldown_until, m)
    ] or all_candidates

    last_exc: Optional[Exception] = None
    for model_name in candidates:
        attempt_cfg = config
        if fast_thinking and config.thinking_config is None:
            with _state_lock:
                skip_thinking = model_name in _gemini_thinking_unsupported
            if not skip_thinking:
                tc = _fast_thinking_config(model_name)
                if tc is not None:
                    attempt_cfg = config.model_copy(update={"thinking_config": tc})
        try:
            response = client.models.generate_content(
                model=model_name,
                contents=contents,
                config=attempt_cfg,
            )
            return response, model_name
        except Exception as exc:
            msg = str(exc).lower()
            if (
                attempt_cfg is not config
                and ("thinking" in msg or "invalid argument" in msg or "400" in msg)
            ):
                with _state_lock:
                    _gemini_thinking_unsupported.add(model_name)
                try:
                    response = client.models.generate_content(
                        model=model_name,
                        contents=contents,
                        config=config,
                    )
                    return response, model_name
                except Exception as retry_exc:
                    exc = retry_exc
                    msg = str(exc).lower()
            logger.warning("Gemini model %s failed: %s", model_name, exc)
            last_exc = exc
            if "429" in msg or "quota" in msg or "resource_exhausted" in msg:
                _set_cooldown(
                    _gemini_model_cooldown_until,
                    model_name,
                    _parse_retry_delay_seconds(msg, 120.0),
                )
            elif (
                "503" in msg
                or "504" in msg
                or "unavailable" in msg
                or "high demand" in msg
                or "deadline_exceeded" in msg
                or "timeout" in msg
                or "timed out" in msg
            ):
                _set_cooldown(_gemini_model_cooldown_until, model_name, 30.0)
            if "401" in msg or "403" in msg or "api key" in msg:
                break
    raise last_exc or RuntimeError("All Gemini fallback models failed.")


def _call_gemini_json(
    system_prompt: str,
    user_prompt: str,
    gemini_key: str,
    schema_cls: type[ModelT],
    parser,
    temperature: float = 0.3,
    max_output_tokens: int = 1200,
    fast_thinking: bool = True,
):
    response, _ = _generate_gemini_content(
        gemini_key=gemini_key,
        contents=user_prompt,
        config=types.GenerateContentConfig(
            system_instruction=system_prompt,
            response_mime_type="application/json",
            response_schema=schema_cls,
            temperature=temperature,
            max_output_tokens=max_output_tokens,
        ),
        fast_thinking=fast_thinking,
    )
    return parser(_safe_gemini_text(response))


_MALAYALAM_CHAR_RE = re.compile(r"[\u0D00-\u0D7F]")


def _normalize_language(raw: Optional[str]) -> str:
    value = (raw or "auto").strip().lower()
    if value in ("auto", ""):
        return "auto"
    if value.startswith("ml") or value == "malayalam":
        return "ml-IN"
    return "en-US"


def _contains_malayalam(text: str) -> bool:
    return bool(_MALAYALAM_CHAR_RE.search(text or ""))


def _resolve_response_language(preferred: Optional[str], user_text: str = "") -> str:
    norm = _normalize_language(preferred)
    if norm == "ml-IN" or _contains_malayalam(user_text):
        return "ml-IN"
    if norm == "auto":
        return "auto"
    return "en-US"


def _call_groq_assist(
    system_prompt: str,
    user_prompt: str,
    groq_key: str,
    *,
    max_tokens: int = 220,
) -> AssistModelOutput:
    return _call_groq_json(
        system_prompt,
        user_prompt,
        groq_key,
        _parse_assist_output,
        temperature=0.4,
        max_tokens=max_tokens,
    )


_PLAIN_ASSIST_SYSTEM_PROMPT = (
    "You are Glide AI, a friendly, helpful, blind-accessible voice assistant powered by Gemini. "
    "Answer the user directly in 1 to 3 clear, natural spoken sentences. "
    "Output plain spoken English only. Never return JSON, braces, field names, markdown, "
    "asterisks, hashtags, backticks, underscores, bullet lists, or emojis."
)

_PLAIN_ASSIST_SYSTEM_PROMPT_ML = (
    "You are Glide AI, a friendly, helpful, blind-accessible voice assistant. "
    "Answer the user directly in 1 to 3 clear, natural spoken Malayalam sentences using Malayalam script (മലയാളം). "
    "Output plain spoken Malayalam only. Never return JSON, braces, field names, markdown, "
    "asterisks, hashtags, backticks, underscores, bullet lists, or emojis."
)

_PLAIN_ASSIST_SYSTEM_PROMPT_AUTO = (
    "You are Glide AI, a friendly, helpful, blind-accessible voice assistant. "
    "Automatically match the user's spoken language: if the user asked in Malayalam or Manglish, "
    "answer in natural spoken Malayalam script (മലയാളം); if the user asked in English (even if transcribed in Malayalam letters), "
    "answer in clear spoken English. Answer in 1 to 3 concise spoken sentences. "
    "Never return JSON, braces, field names, markdown, asterisks, hashtags, backticks, underscores, bullet lists, or emojis."
)


def _call_gemini_assist(
    system_prompt: str,
    user_prompt: str,
    gemini_key: str,
    *,
    max_tokens: int = 220,
    plain_prompt: str = _PLAIN_ASSIST_SYSTEM_PROMPT,
    plain_max_tokens: int = 180,
) -> AssistModelOutput:
    try:
        # Use JSON mode directly (skips slow schema rejections and cuts round trips).
        response, _ = _generate_gemini_content(
            gemini_key=gemini_key,
            contents=user_prompt,
            config=types.GenerateContentConfig(
                system_instruction=system_prompt,
                response_mime_type="application/json",
                temperature=0.4,
                max_output_tokens=max_tokens,
            ),
            fast_thinking=True,
        )
        return _parse_assist_output(_safe_gemini_text(response))
    except Exception as json_exc:
        if _is_non_retryable_error(json_exc):
            raise
        logger.warning(
            "Gemini JSON assist failed (%s); retrying plain spoken text.",
            json_exc,
        )
        raw_plain = _call_gemini_text(
            plain_prompt,
            user_prompt,
            gemini_key,
            max_output_tokens=plain_max_tokens,
        )
        # Defensive unwrap in case the model still emits a JSON object.
        try:
            return _parse_assist_output(raw_plain)
        except Exception:
            cleaned = clean_for_speech(raw_plain)
            if not cleaned or cleaned.startswith("{"):
                raise json_exc
            return AssistModelOutput(reply=cleaned, intent="none")


def _call_groq_code_help(
    system_prompt: str, user_prompt: str, groq_key: str
) -> CodeHelpModelOutput:
    return _call_groq_json(
        system_prompt,
        user_prompt,
        groq_key,
        _parse_code_help_output,
        temperature=0.2,
        max_tokens=1400,
    )


def _call_gemini_code_help(
    system_prompt: str, user_prompt: str, gemini_key: str
) -> CodeHelpModelOutput:
    return _call_gemini_json(
        system_prompt,
        user_prompt,
        gemini_key,
        CodeHelpModelOutput,
        _parse_code_help_output,
        temperature=0.2,
        max_output_tokens=1400,
        fast_thinking=True,
    )


def _call_deepseek_raw(
    system_prompt: str,
    user_prompt: str,
    deepseek_key: str,
    *,
    json_mode: bool = False,
    temperature: float = 0.4,
    max_tokens: int = 240,
    disable_thinking: bool = True,
) -> str:
    payload: dict = {
        "model": DEEPSEEK_MODEL,
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        "temperature": temperature,
        "max_tokens": max_tokens,
        "stream": False,
    }
    if disable_thinking:
        payload["thinking"] = {"type": "disabled"}
    if json_mode:
        payload["response_format"] = {"type": "json_object"}

    headers = {
        "Content-Type": "application/json",
        "Authorization": f"Bearer {deepseek_key}",
    }
    resp = _deepseek_http_client.post(
        f"{DEEPSEEK_BASE_URL}/chat/completions",
        json=payload,
        headers=headers,
    )
    if (
        resp.status_code == 400
        and disable_thinking
        and "thinking" in resp.text.lower()
    ):
        payload.pop("thinking", None)
        resp = _deepseek_http_client.post(
            f"{DEEPSEEK_BASE_URL}/chat/completions",
            json=payload,
            headers=headers,
        )

    if resp.status_code >= 400:
        raise RuntimeError(f"HTTP {resp.status_code}: {resp.text[:240]}")

    data = resp.json()
    choices = data.get("choices") or []
    if not choices:
        raise RuntimeError("DeepSeek returned no choices.")
    message = choices[0].get("message") or {}
    return str(message.get("content") or "").strip()


def _call_deepseek_text(
    system_prompt: str,
    user_prompt: str,
    deepseek_key: str,
    *,
    max_tokens: int = 220,
) -> str:
    return clean_for_speech(
        _call_deepseek_raw(
            system_prompt,
            user_prompt,
            deepseek_key,
            json_mode=False,
            temperature=0.3,
            max_tokens=max_tokens,
        )
    )


def _call_deepseek_assist(
    system_prompt: str,
    user_prompt: str,
    deepseek_key: str,
    *,
    max_tokens: int = 220,
    plain_prompt: Optional[str] = None,
    plain_max_tokens: int = 180,
) -> AssistModelOutput:
    try:
        raw = _call_deepseek_raw(
            system_prompt,
            user_prompt,
            deepseek_key,
            json_mode=True,
            temperature=0.4,
            max_tokens=max_tokens,
        )
        return _parse_assist_output(raw)
    except Exception as json_exc:
        if _is_non_retryable_error(json_exc):
            raise
        logger.warning(
            "DeepSeek JSON assist failed (%s); retrying plain spoken text.",
            json_exc,
        )
        raw_plain = _call_deepseek_raw(
            plain_prompt or _PLAIN_ASSIST_SYSTEM_PROMPT,
            user_prompt,
            deepseek_key,
            json_mode=False,
            temperature=0.4,
            max_tokens=plain_max_tokens,
        )
        try:
            return _parse_assist_output(raw_plain)
        except Exception:
            cleaned = clean_for_speech(raw_plain)
            if not cleaned or cleaned.startswith("{"):
                raise json_exc
            return AssistModelOutput(reply=cleaned, intent="none")


def _call_deepseek_code_help(
    system_prompt: str, user_prompt: str, deepseek_key: str
) -> CodeHelpModelOutput:
    raw = _call_deepseek_raw(
        system_prompt,
        user_prompt,
        deepseek_key,
        json_mode=True,
        temperature=0.2,
        max_tokens=1400,
    )
    return _parse_code_help_output(raw)


def _normalize_provider(raw: Optional[str]) -> str:
    value = (raw or "auto").strip().lower()
    if value in ("gemini", "deepseek", "groq", "auto"):
        return value
    return "auto"


def _run_with_fallback(
    groq_fn,
    gemini_fn,
    system_prompt: str,
    user_prompt: str,
    deepseek_fn=None,
    preferred_provider: Optional[str] = "auto",
) -> tuple[object, str]:
    groq_key, gemini_key, deepseek_key = _get_api_keys()
    pref = _normalize_provider(preferred_provider)

    candidates: dict[str, tuple[str, object, str]] = {
        "gemini": (gemini_key, gemini_fn, f"gemini:{GEMINI_MODEL}"),
        "groq": (groq_key, groq_fn, f"groq:{GROQ_MODEL}"),
    }
    if deepseek_fn is not None:
        candidates["deepseek"] = (
            deepseek_key,
            deepseek_fn,
            f"deepseek:{DEEPSEEK_MODEL}",
        )

    if pref == "deepseek" and not deepseek_key:
        raise HTTPException(
            status_code=503,
            detail="DEEPSEEK_API_KEY is not configured on the server. Add DEEPSEEK_API_KEY in Render environment variables or switch AI Model to Gemini.",
        )
    if pref == "gemini" and not gemini_key:
        raise HTTPException(
            status_code=503,
            detail="GEMINI_API_KEY is not configured on the server.",
        )
    if pref == "groq" and not groq_key:
        raise HTTPException(
            status_code=503,
            detail="GROQ_API_KEY is not configured on the server.",
        )

    if not groq_key and not gemini_key and not deepseek_key:
        raise HTTPException(
            status_code=503,
            detail="No API keys configured. Add GEMINI_API_KEY, DEEPSEEK_API_KEY, or GROQ_API_KEY.",
        )

    order_map = {
        "auto": ["gemini", "deepseek", "groq"],
        "gemini": ["gemini", "deepseek", "groq"],
        "deepseek": ["deepseek", "gemini", "groq"],
        "groq": ["groq", "gemini", "deepseek"],
    }
    order = order_map[pref]
    ready_order = [
        n for n in order if not _is_cooled_down(_provider_cooldown_until, n)
    ]
    cooled_order = [n for n in order if _is_cooled_down(_provider_cooldown_until, n)]
    effective_order = ready_order + cooled_order

    errors: list[str] = []
    for name in effective_order:
        entry = candidates.get(name)
        if entry is None:
            continue
        key, fn, label = entry
        if not key or fn is None:
            continue
        try:
            return fn(system_prompt, user_prompt, key), label
        except Exception as exc:
            cooldown_s = _provider_cooldown_seconds(exc)
            if cooldown_s > 0:
                _set_cooldown(_provider_cooldown_until, name, cooldown_s)
            logger.warning("%s call failed, attempting fallback: %s", name, exc)
            errors.append(f"{name} failed: {exc}")

    raise HTTPException(
        status_code=503,
        detail="Unable to generate assistant response. " + " | ".join(errors),
    )


def _call_groq_text(
    system_prompt: str, user_prompt: str, groq_key: str, *, max_tokens: int = 240
) -> str:
    client = _get_groq_client(groq_key)
    completion = client.chat.completions.create(
        model=GROQ_MODEL,
        messages=[
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        temperature=0.3,
        max_tokens=max_tokens,
    )
    return clean_for_speech(completion.choices[0].message.content or "")


def _call_gemini_text(
    system_prompt: str,
    user_prompt: str,
    gemini_key: str,
    *,
    max_output_tokens: int = 240,
) -> str:
    response, _ = _generate_gemini_content(
        gemini_key=gemini_key,
        contents=user_prompt,
        config=types.GenerateContentConfig(
            system_instruction=system_prompt,
            temperature=0.3,
            max_output_tokens=max_output_tokens,
        ),
        fast_thinking=True,
    )
    return clean_for_speech(_safe_gemini_text(response))


def summarize_document_for_speech(
    filename: str,
    text: str,
    preferred_provider: Optional[str] = "auto",
    language: Optional[str] = "en-US",
) -> str:
    groq_key, gemini_key, deepseek_key = _get_api_keys()
    pref = _normalize_provider(preferred_provider)
    lang = _normalize_language(language)
    excerpt = text[:MAX_DOC_CONTEXT_CHARS]
    if lang == "ml-IN":
        system_prompt = (
            "You are Glide AI, an assistant for blind and low-vision users. "
            "Summarize the provided document in exactly 3 concise sentences in natural spoken Malayalam script (മലയാളം) "
            "suitable for text-to-speech audio. Do not use markdown symbols, bullet points, asterisks, hashtags, or formatting characters."
        )
        max_out = 440
    else:
        system_prompt = (
            "You are Glide AI, an assistant for blind and low-vision users. "
            "Summarize the provided document in exactly 3 concise sentences suitable for spoken audio. "
            "Do not use markdown symbols, bullet points, asterisks, hashtags, or formatting characters."
        )
        max_out = 240
    user_prompt = f"Document filename: {filename}\n\nDocument content:\n{excerpt}"

    providers = {
        "gemini": (
            gemini_key,
            lambda sp, up, key: _call_gemini_text(
                sp, up, key, max_output_tokens=max_out
            ),
        ),
        "deepseek": (
            deepseek_key,
            lambda sp, up, key: _call_deepseek_text(
                sp, up, key, max_tokens=max_out
            ),
        ),
        "groq": (
            groq_key,
            lambda sp, up, key: _call_groq_text(sp, up, key, max_tokens=max_out),
        ),
    }
    order_map = {
        "auto": ["gemini", "deepseek", "groq"],
        "gemini": ["gemini", "deepseek", "groq"],
        "deepseek": ["deepseek", "gemini", "groq"],
        "groq": ["groq", "gemini", "deepseek"],
    }
    order = order_map[pref]
    ready_order = [
        n for n in order if not _is_cooled_down(_provider_cooldown_until, n)
    ]
    cooled_order = [n for n in order if _is_cooled_down(_provider_cooldown_until, n)]
    for name in ready_order + cooled_order:
        key, fn = providers[name]
        if not key:
            continue
        try:
            summary = fn(system_prompt, user_prompt, key)
            if summary:
                return summary
        except Exception as exc:
            cooldown_s = _provider_cooldown_seconds(exc)
            if cooldown_s > 0:
                _set_cooldown(_provider_cooldown_until, name, cooldown_s)
            logger.warning("%s document summary failed: %s", name, exc)

    word_count = len(text.split())
    preview = clean_for_speech(text[:220])
    return (
        f"Loaded {filename} with about {word_count} words. "
        f"The document starts with: {preview}. "
        "Add your Groq or Gemini API key in the backend environment file for a full AI summary, or ask a question about it now."
    )


def _insert_task(title: str) -> dict:
    cleaned = clean_for_speech(title)[:MAX_TASK_TITLE_LENGTH].strip()
    if not cleaned:
        raise HTTPException(status_code=400, detail="Task title cannot be empty.")

    with get_db_connection() as conn:
        cursor = conn.execute(
            "INSERT INTO tasks (title, completed) VALUES (?, 0)",
            (cleaned,),
        )
        conn.commit()
        row = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks WHERE id = ?",
            (cursor.lastrowid,),
        ).fetchone()
    return row_to_task(row)


def _find_matching_tasks(target_text: Optional[str]) -> list[dict]:
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks ORDER BY id DESC"
        ).fetchall()
    tasks = [row_to_task(r) for r in rows]
    if not tasks:
        return []

    query = (target_text or "").strip().lower()
    if not query:
        return []

    exact = [t for t in tasks if t["title"].strip().lower() == query]
    if exact:
        return exact

    substring = [t for t in tasks if query in t["title"].strip().lower()]
    if substring:
        return substring

    # Split on whitespace and strip punctuation so Malayalam combining marks stay intact.
    raw_tokens = [
        re.sub(r"[\.,!?;:\"'`()\[\]{}<>|/\\]+", "", tok).strip()
        for tok in query.split()
    ]
    tokens = [
        tok
        for tok in raw_tokens
        if tok and tok not in _TASK_STOP_WORDS and len(tok) > 1
    ]
    if not tokens:
        return []

    scored: list[tuple[int, dict]] = []
    for task in tasks:
        title_lower = task["title"].strip().lower()
        hits = sum(1 for tok in tokens if tok in title_lower)
        if hits > 0:
            scored.append((hits, task))
    scored.sort(key=lambda item: item[0], reverse=True)
    if not scored:
        return []
    top_score = scored[0][0]
    return [task for score, task in scored if score == top_score]


def _delete_tasks_by_ids(
    task_ids: list[int],
    action_type: str = "delete_task",
    titles: Optional[list[str]] = None,
    language: str = "en-US",
) -> dict:
    is_ml = _normalize_language(language) == "ml-IN"
    if not task_ids:
        return {
            "reply": (
                "ഡിലീറ്റ് ചെയ്യാൻ ടാസ്കുകളൊന്നും കണ്ടെത്തിയില്ല."
                if is_ml
                else "No matching tasks remained to delete."
            ),
            "requires_confirmation": False,
            "pending_description": None,
            "action_executed": False,
            "tasks_changed": False,
            "new_task": None,
            "task": None,
        }

    placeholders = ",".join("?" for _ in task_ids)
    with get_db_connection() as conn:
        cursor = conn.execute(
            f"DELETE FROM tasks WHERE id IN ({placeholders})",
            task_ids,
        )
        conn.commit()
        deleted_count = cursor.rowcount

    if action_type == "clear_completed":
        if is_ml:
            reply = f"പൂർത്തിയായ {deleted_count} ടാസ്കുകൾ നീക്കം ചെയ്തു."
        else:
            noun = "task" if deleted_count == 1 else "tasks"
            reply = f"Cleared {deleted_count} completed {noun}."
    else:
        title_list = titles or []
        if is_ml:
            if deleted_count == 1 and len(title_list) == 1:
                reply = f"{title_list[0]} എന്ന ടാസ്ക് ഡിലീറ്റ് ചെയ്തു."
            else:
                reply = f"{deleted_count} ടാസ്കുകൾ ഡിലീറ്റ് ചെയ്തു."
        elif deleted_count == 1 and len(title_list) == 1:
            reply = f"Deleted task {title_list[0]}."
        else:
            noun = "task" if deleted_count == 1 else "tasks"
            reply = f"Deleted {deleted_count} {noun}."

    return {
        "reply": reply,
        "requires_confirmation": False,
        "pending_description": None,
        "action_executed": deleted_count > 0,
        "tasks_changed": deleted_count > 0,
        "new_task": None,
        "task": None,
    }


def _delete_tasks_immediately(
    matched_tasks: list[dict], language: str = "en-US"
) -> dict:
    global PENDING_ACTION
    with _state_lock:
        PENDING_ACTION = None
    return _delete_tasks_by_ids(
        task_ids=[t["id"] for t in matched_tasks],
        action_type="delete_task",
        titles=[t["title"] for t in matched_tasks],
        language=language,
    )


def _clear_completed_immediately(language: str = "en-US") -> dict:
    global PENDING_ACTION
    is_ml = _normalize_language(language) == "ml-IN"
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks WHERE completed = 1 ORDER BY id DESC"
        ).fetchall()

    with _state_lock:
        PENDING_ACTION = None

    if not rows:
        return {
            "reply": (
                "പൂർത്തിയായ ടാസ്കുകളൊന്നുമില്ല."
                if is_ml
                else "There are no completed tasks to clear."
            ),
            "requires_confirmation": False,
            "pending_description": None,
            "action_executed": False,
            "tasks_changed": False,
            "new_task": None,
            "task": None,
        }

    return _delete_tasks_by_ids(
        task_ids=[r["id"] for r in rows],
        action_type="clear_completed",
        language=language,
    )


def _execute_pending_action() -> dict:
    global PENDING_ACTION
    with _state_lock:
        if PENDING_ACTION is None:
            return {
                "reply": "There is no pending action to confirm.",
                "requires_confirmation": False,
                "pending_description": None,
                "action_executed": False,
                "tasks_changed": False,
            }
        action = PENDING_ACTION
        PENDING_ACTION = None

    return _delete_tasks_by_ids(
        task_ids=action.get("task_ids", []),
        action_type=action["type"],
        titles=action.get("titles", []),
    )


def _cancel_pending_action() -> dict:
    global PENDING_ACTION
    with _state_lock:
        PENDING_ACTION = None
    return {
        "reply": "Action cancelled.",
        "requires_confirmation": False,
        "pending_description": None,
        "action_executed": False,
        "tasks_changed": False,
    }


@asynccontextmanager
async def lifespan(_: FastAPI):
    init_db()
    yield


app = FastAPI(title=APP_NAME, lifespan=lifespan)

raw_origins = os.getenv("ALLOWED_ORIGINS", "*").strip()
allowed_origins = [o.strip() for o in raw_origins.split(",") if o.strip()] or ["*"]

app.add_middleware(
    CORSMiddleware,
    allow_origins=allowed_origins,
    allow_credentials="*" not in allowed_origins,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.api_route("/", methods=["GET", "HEAD"])
def root() -> dict:
    return {
        "status": "ok",
        "app": APP_NAME,
        "docs": "/docs",
    }


@app.get("/favicon.ico", include_in_schema=False)
def favicon() -> Response:
    return Response(status_code=204)


@app.api_route("/health", methods=["GET", "HEAD"])
def health_check() -> dict:
    doc_name, doc_text = _get_active_document_snapshot()
    pending = _get_pending_action()
    groq_key, gemini_key, deepseek_key = _get_api_keys()
    return {
        "status": "ok",
        "app_name": APP_NAME,
        "active_document": doc_name,
        "active_document_info": (
            {
                "name": doc_name,
                "char_count": len(doc_text),
                "word_count": len(doc_text.split()),
            }
            if doc_name
            else None
        ),
        "pending_confirmation": pending is not None,
        "pending_description": pending["description"] if pending else None,
        "ai_configured": {
            "groq": bool(groq_key),
            "gemini": bool(gemini_key),
            "deepseek": bool(deepseek_key),
        },
        "models": {
            "gemini": GEMINI_MODEL,
            "deepseek": DEEPSEEK_MODEL,
            "groq": GROQ_MODEL,
        },
        "languages": ["en-US", "ml-IN"],
        "task_counts": _get_task_counts(),
    }


@app.get("/document")
def get_active_document() -> dict:
    doc_name, doc_text = _get_active_document_snapshot()
    if not doc_name:
        return {"active_document": None}
    return {
        "active_document": {
            "name": doc_name,
            "char_count": len(doc_text),
            "word_count": len(doc_text.split()),
            "preview": doc_text[:400],
        }
    }


@app.get("/tasks")
def list_tasks() -> dict:
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks ORDER BY id DESC"
        ).fetchall()
    return {"tasks": [row_to_task(row) for row in rows]}


@app.post("/tasks", status_code=201)
def create_task(request: CreateTaskRequest) -> dict:
    task = _insert_task(request.title)
    return {
        "task": task,
        "reply": f"Added task {task['title']}.",
    }


@app.post("/tasks/request-clear-completed")
def request_clear_completed() -> dict:
    return _clear_completed_immediately()


@app.post("/tasks/{task_id}/toggle")
def toggle_task(task_id: int) -> dict:
    with get_db_connection() as conn:
        row = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks WHERE id = ?",
            (task_id,),
        ).fetchone()
        if row is None:
            raise HTTPException(status_code=404, detail="Task not found.")

        new_completed = 0 if row["completed"] else 1
        conn.execute(
            "UPDATE tasks SET completed = ? WHERE id = ?",
            (new_completed, task_id),
        )
        conn.commit()
        updated = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks WHERE id = ?",
            (task_id,),
        ).fetchone()

    task = row_to_task(updated)
    status_word = "completed" if task["completed"] else "active"
    spoken_reply = f"Marked {task['title']} as {status_word}."
    return {
        "task": task,
        "reply": spoken_reply,
    }


@app.post("/tasks/{task_id}/request-delete")
def request_delete_task(task_id: int) -> dict:
    with get_db_connection() as conn:
        row = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks WHERE id = ?",
            (task_id,),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="Task not found.")
    return _delete_tasks_immediately([row_to_task(row)])


@app.delete("/tasks/{task_id}")
def delete_task(task_id: int) -> dict:
    return request_delete_task(task_id)


@app.post("/confirm")
def confirm_pending_action() -> dict:
    return _execute_pending_action()


@app.post("/cancel")
def cancel_pending_action() -> dict:
    return _cancel_pending_action()


@app.post("/assist")
def assist(request: AssistRequest) -> dict:
    user_text = request.text.strip()
    if not user_text:
        raise HTTPException(status_code=400, detail="Input text cannot be empty.")

    # Deterministic guardrail check before calling any LLM.
    if _get_pending_action() is not None:
        if _CANCEL_PATTERN.search(user_text):
            return _cancel_pending_action()
        if _CONFIRM_PATTERN.search(user_text):
            return _execute_pending_action()

    doc_name, doc_text = _get_active_document_snapshot()
    raw_pref_lang = _normalize_language(request.language)
    is_auto = raw_pref_lang == "auto"
    response_lang = _resolve_response_language(request.language, user_text)
    is_ml = response_lang == "ml-IN"

    # Instant deterministic safe preset action fast path (~0 ms, no LLM needed).
    quick_action = _match_quick_device_action(
        user_text, is_ml=(is_ml or _contains_malayalam(user_text))
    )
    if quick_action is not None:
        quick_reply, client_action = quick_action
        detected_quick_lang = "ml-IN" if _contains_malayalam(quick_reply) else "en-US"
        return {
            "reply": quick_reply,
            "intent": "device_action",
            "target_text": client_action.get("arg"),
            "new_task": None,
            "task": None,
            "client_action": client_action,
            "requires_confirmation": False,
            "pending_description": None,
            "tasks_changed": False,
            "language": detected_quick_lang,
            "provider": "quick-action",
        }

    allowed_actions_hint = (
        "open_youtube, open_maps, open_whatsapp, open_dialer, open_sms, open_gmail, "
        "open_search, open_spotify, open_calendar, open_camera_scene, open_camera_ocr, "
        "open_code_help, open_tasks, open_history, open_settings, switch_malayalam, "
        "switch_english, switch_theme, stop_speaking"
    )

    if is_auto:
        system_prompt = (
            "You are Glide AI, a friendly, helpful, blind-accessible voice assistant. "
            "Automatically detect the user's language from what they asked: "
            "if they spoke or wrote in Malayalam or Manglish (Malayalam in English letters), reply in clear, natural spoken Malayalam script (മലയാളം) and set \"language\" to \"ml-IN\". "
            "If they spoke or wrote in English (even if speech recognition transcribed English words in Malayalam letters like ഹലോ, വാട്ട് ഈസ് ദി ടൈം, or ഓപ്പൺ യൂട്യൂബ്), "
            "reply in clear, natural spoken English and set \"language\" to \"en-US\". "
            "Never leave the reply blank. Keep every answer concise (1 to 3 clear spoken sentences unless asked for detail) "
            "and optimized for text-to-speech audio. Never use markdown symbols such as asterisks, hashtags, backticks, "
            "underscores, emojis, or bullet lists. "
            "Always reply with a valid JSON object using English keys: "
            '"reply" (concise spoken string in the matched language), '
            '"language" ("ml-IN" or "en-US"), '
            '"intent" (one of "add_task", "delete_task", "clear_completed", "device_action", or "none"), '
            '"action" (when intent is "device_action", one of: ' + allowed_actions_hint + '; otherwise null), '
            '"target_text" (short task title, search query, phone digits, theme name, or null), and '
            '"new_task" (same short task title when intent is add_task, otherwise null). '
            "No confirmation is needed to delete tasks or clear completed tasks. "
            "For safe web/app requests (YouTube, Maps, WhatsApp, dialer, Gmail, Spotify, search, camera, tasks, settings, theme), "
            'set intent to "device_action" and action to the matching allowlisted name.'
        )
    elif is_ml:
        system_prompt = (
            "You are Glide AI, a friendly, helpful, blind-accessible voice assistant. "
            "Always reply directly to whatever the user asks—questions, conversation, advice, coding, math, "
            "daily help, or commands—in clear, natural spoken Malayalam using Malayalam script (മലയാളം). "
            "Understand Malayalam, Manglish (Malayalam written in English letters), and English input seamlessly. "
            "Never leave the reply blank. Keep every answer concise (1 to 3 clear spoken sentences unless asked for detail) "
            "and optimized for text-to-speech audio. Never use markdown symbols such as asterisks, hashtags, backticks, "
            "underscores, emojis, or bullet lists. "
            "Always reply with a valid JSON object using English keys: "
            '"reply" (concise spoken Malayalam string in മലയാളം script), '
            '"intent" (one of "add_task", "delete_task", "clear_completed", "device_action", or "none"), '
            '"action" (when intent is "device_action", one of: ' + allowed_actions_hint + '; otherwise null), '
            '"target_text" (short task title, search query, phone digits, theme name, or null), and '
            '"new_task" (same short task title when intent is add_task, otherwise null). '
            "No confirmation is needed to delete tasks or clear completed tasks."
        )
    else:
        system_prompt = (
            "You are Glide AI, a friendly, helpful, blind-accessible voice assistant powered by Gemini. "
            "Always reply directly to whatever the user asks—questions, conversation, advice, coding, math, "
            "daily help, or commands—in clear, natural spoken English. Never leave the reply blank. "
            "Keep every answer concise (1 to 3 clear sentences unless the user asks for detail) and optimized "
            "for text-to-speech audio. Never use markdown symbols such as asterisks, hashtags, backticks, "
            "underscores, emojis, or bullet lists. "
            "Always reply with a valid JSON object containing these keys: "
            '"reply" (concise spoken string), '
            '"intent" (one of "add_task", "delete_task", "clear_completed", "device_action", or "none"), '
            '"action" (when intent is "device_action", one of: ' + allowed_actions_hint + '; otherwise null), '
            '"target_text" (short task title, search query, phone digits, theme name, or null), and '
            '"new_task" (same short task title when intent is add_task, otherwise null). '
            "No confirmation is needed to delete tasks or clear completed tasks. "
            "For safe web/app requests (YouTube, Maps, WhatsApp, dialer, Gmail, Spotify, search, camera, tasks, settings, language, theme), "
            'set intent to "device_action" and action to the matching allowlisted name.'
        )

    if doc_name and doc_text:
        context_block = doc_text[:MAX_DOC_CONTEXT_CHARS]
        user_prompt = (
            f"Active document loaded: {doc_name}\n"
            f"Document content:\n{context_block}\n\n"
            f"User request: {user_text}"
        )
    else:
        user_prompt = f"User request: {user_text}"

    if is_ml or is_auto:
        # Malayalam Unicode requires ~2.5-3x more tokens than English.
        assist_max_tokens = 440
        plain_max_tokens = 340
        plain_sys = _PLAIN_ASSIST_SYSTEM_PROMPT_AUTO if is_auto else _PLAIN_ASSIST_SYSTEM_PROMPT_ML
        gemini_fn = lambda sp, up, key: _call_gemini_assist(
            sp,
            up,
            key,
            max_tokens=assist_max_tokens,
            plain_prompt=plain_sys,
            plain_max_tokens=plain_max_tokens,
        )
        deepseek_fn = lambda sp, up, key: _call_deepseek_assist(
            sp,
            up,
            key,
            max_tokens=assist_max_tokens,
            plain_prompt=plain_sys,
            plain_max_tokens=plain_max_tokens,
        )
        groq_fn = lambda sp, up, key: _call_groq_assist(
            sp, up, key, max_tokens=assist_max_tokens
        )
    else:
        gemini_fn = _call_gemini_assist
        deepseek_fn = _call_deepseek_assist
        groq_fn = _call_groq_assist

    raw_result, provider_used = _run_with_fallback(
        groq_fn,
        gemini_fn,
        system_prompt,
        user_prompt,
        deepseek_fn=deepseek_fn,
        preferred_provider=request.provider,
    )
    result: AssistModelOutput = raw_result  # type: ignore[assignment]
    if is_auto:
        # In auto mode, pick TTS voice language from the actual reply script so
        # English replies to phonetically transcribed Malayalam input use an English voice.
        final_lang = "ml-IN" if _contains_malayalam(result.reply) else "en-US"
    else:
        final_lang = (
            "ml-IN" if (is_ml or _contains_malayalam(result.reply)) else "en-US"
        )
    final_is_ml = final_lang == "ml-IN"

    if result.intent == "delete_task":
        matched = _find_matching_tasks(result.target_text or user_text)
        if not matched:
            return {
                "reply": (
                    "ഡിലീറ്റ് ചെയ്യാൻ പൊരുത്തപ്പെടുന്ന ടാസ്ക് കണ്ടെത്താനായില്ല."
                    if final_is_ml
                    else "I could not find a matching task to delete."
                ),
                "requires_confirmation": False,
                "pending_description": None,
                "action_executed": False,
                "tasks_changed": False,
                "new_task": None,
                "task": None,
                "language": final_lang,
                "provider": provider_used,
            }
        deleted = _delete_tasks_immediately(matched, language=final_lang)
        deleted["language"] = final_lang
        deleted["provider"] = provider_used
        return deleted

    if result.intent == "clear_completed":
        cleared = _clear_completed_immediately(language=final_lang)
        cleared["language"] = final_lang
        cleared["provider"] = provider_used
        return cleared

    created_task = None
    task_title = result.new_task or (
        result.target_text if result.intent == "add_task" else None
    )
    if result.intent == "add_task" and task_title:
        created_task = _insert_task(task_title)
        task_title = created_task["title"]

    client_action = None
    if result.intent == "device_action" and result.action:
        client_action = _build_client_action(
            result.action, result.target_text, is_ml=final_is_ml
        )

    return {
        "reply": result.reply,
        "intent": result.intent,
        "target_text": result.target_text,
        "new_task": task_title if created_task else None,
        "task": created_task,
        "client_action": client_action,
        "requires_confirmation": False,
        "pending_description": None,
        "tasks_changed": created_task is not None,
        "language": final_lang,
        "provider": provider_used,
    }


@app.post("/code-help")
def code_help(request: CodeHelpRequest) -> dict:
    question = request.question.strip()
    if not question:
        raise HTTPException(status_code=400, detail="Question cannot be empty.")

    code_input = (request.code or "").strip()
    source_name = "pasted snippet"
    if not code_input:
        doc_name, doc_text = _get_active_document_snapshot()
        code_input = doc_text.strip()
        source_name = doc_name or "active document"

    response_lang = _resolve_response_language(request.language, question)
    if response_lang == "ml-IN":
        system_prompt = (
            "You are Glide AI Coding Copilot for blind and low-vision developers. "
            "Reply strictly with a valid JSON object containing exactly two English keys: "
            '"spoken_summary" and "code_fix". '
            'For "spoken_summary", write clear, natural spoken Malayalam script (മലയാളം) with zero markdown symbols, '
            "zero code fences, and no raw punctuation dumps. "
            "Structure spoken_summary strictly into 4 short spoken parts using these English labels so the UI parses them cleanly: "
            "Scope or File: ... Function: ... Issue: ... Fix: ... "
            'For "code_fix", provide only the clean corrected code snippet without markdown fences, '
            "or an empty string if no code change is needed."
        )
    else:
        system_prompt = (
            "You are Glide AI Coding Copilot for blind and low-vision developers. "
            "Reply strictly with a valid JSON object containing exactly two keys: "
            '"spoken_summary" and "code_fix". '
            'For "spoken_summary", write plain spoken English with zero markdown symbols, zero code fences, '
            "and no raw punctuation dumps like reading brackets or semicolons aloud. "
            "Structure spoken_summary strictly into 4 short spoken parts labeled cleanly as: "
            "Scope or File: ... Function: ... Issue: ... Fix: ... "
            'For "code_fix", provide only the clean corrected code snippet without markdown fences, '
            "or an empty string if no code change is needed."
        )

    if code_input:
        user_prompt = (
            f"Source: {source_name}\n"
            f"Code:\n{code_input[:MAX_DOC_CONTEXT_CHARS]}\n\n"
            f"Developer question: {question}"
        )
    else:
        user_prompt = (
            "No code snippet or document is loaded.\n\n"
            f"Developer question: {question}"
        )

    raw_result, provider_used = _run_with_fallback(
        _call_groq_code_help,
        _call_gemini_code_help,
        system_prompt,
        user_prompt,
        deepseek_fn=_call_deepseek_code_help,
        preferred_provider=request.provider,
    )
    result: CodeHelpModelOutput = raw_result  # type: ignore[assignment]

    return {
        "spoken_summary": result.spoken_summary,
        "code_fix": result.code_fix,
        "reply": result.spoken_summary,
        "source": source_name if code_input else None,
        "provider": provider_used,
    }


@app.post("/document")
async def upload_document(
    file: UploadFile = File(...),
    provider: str = Form("auto"),
    language: str = Form("en-US"),
) -> dict:
    file_bytes = await file.read(MAX_DOCUMENT_BYTES + 1)
    if not file_bytes:
        raise HTTPException(status_code=400, detail="Uploaded document is empty.")
    if len(file_bytes) > MAX_DOCUMENT_BYTES:
        raise HTTPException(
            status_code=413,
            detail="Document is too large. Please upload a file smaller than 20 MB.",
        )

    filename = Path(file.filename or "document.txt").name
    extracted_text = extract_document_text(file_bytes, filename, file.content_type)
    if not extracted_text:
        raise HTTPException(
            status_code=400,
            detail="No readable text could be extracted from that file.",
        )

    _set_active_document(filename, extracted_text)

    summary = summarize_document_for_speech(
        filename,
        extracted_text,
        preferred_provider=provider,
        language=language,
    )
    return {
        "document_name": filename,
        "char_count": len(extracted_text),
        "word_count": len(extracted_text.split()),
        "summary": summary,
        "reply": summary,
    }


@app.delete("/document")
def clear_document() -> dict:
    _set_active_document(None, "")
    return {
        "status": "cleared",
        "active_document": None,
        "reply": "Active document removed.",
    }


@app.post("/vision")
async def analyze_vision(
    file: UploadFile = File(...),
    mode: str = Form("scene"),
    language: str = Form("en-US"),
) -> dict:
    normalized_mode = mode.strip().lower()
    if normalized_mode not in ("scene", "ocr"):
        raise HTTPException(
            status_code=400,
            detail="Mode must be either 'scene' or 'ocr'.",
        )

    image_bytes = await file.read(MAX_IMAGE_BYTES + 1)
    if not image_bytes:
        raise HTTPException(status_code=400, detail="Uploaded image is empty.")
    if len(image_bytes) > MAX_IMAGE_BYTES:
        raise HTTPException(
            status_code=413,
            detail="Image is too large. Please upload an image smaller than 15 MB.",
        )

    _, gemini_key, _ = _get_api_keys()
    if not gemini_key:
        raise HTTPException(
            status_code=503,
            detail="GEMINI_API_KEY is not configured in backend/.env.",
        )

    mime_type = detect_image_mime_type(image_bytes, file.filename, file.content_type)

    is_ml = _normalize_language(language) == "ml-IN"
    if normalized_mode == "scene":
        if is_ml:
            prompt = (
                "Describe this image for a blind or low-vision user in clear, concise spoken Malayalam script (മലയാളം). "
                "Mention the setting, main objects, people, spatial layout (left, center, right), and any obstacles or hazards. "
                "Do not use any markdown symbols or bullet points."
            )
        else:
            prompt = (
                "Describe this image for a blind or low-vision user in clear, concise spoken sentences. "
                "Mention the setting, main objects, people, spatial layout using left, center, and right, "
                "any obstacles or hazards, and important details. Do not use any markdown symbols or bullet points."
            )
    elif is_ml:
        prompt = (
            "Read all visible text in this image accurately in natural reading order for spoken audio. "
            "Keep any Malayalam text in Malayalam script and any English text readable naturally. "
            "Output plain speech with no markdown symbols, asterisks, or formatting. "
            "If there is no readable text in the image, say so clearly in Malayalam (മലയാളം)."
        )
    else:
        prompt = (
            "Read all visible text in this image accurately in natural reading order for spoken audio. "
            "Output plain speech with normal punctuation and no markdown symbols, asterisks, or formatting. "
            "If there is no readable text in the image, state that clearly."
        )

    try:
        response, model_used = _generate_gemini_content(
            gemini_key=gemini_key,
            contents=[
                prompt,
                types.Part.from_bytes(data=image_bytes, mime_type=mime_type),
            ],
            config=types.GenerateContentConfig(temperature=0.2),
            fast_thinking=True,
        )
    except Exception as exc:
        raise HTTPException(
            status_code=503, detail=f"Gemini vision failed: {exc}"
        ) from exc

    reply_text = clean_for_speech(_safe_gemini_text(response))
    if not reply_text:
        reply_text = (
            "ഈ ചിത്രത്തിൽ വ്യക്തമായ വിവരങ്ങൾ കണ്ടെത്താനായില്ല."
            if is_ml
            else "I could not detect anything clear in that image."
        )

    return {
        "mode": normalized_mode,
        "mime_type": mime_type,
        "model": model_used,
        "language": "ml-IN" if is_ml else "en-US",
        "reply": reply_text,
    }
