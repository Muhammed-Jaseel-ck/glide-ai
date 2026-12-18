import io
import json
import mimetypes
import os
import re
import sqlite3
from contextlib import asynccontextmanager, contextmanager
from pathlib import Path
from typing import Literal, Optional, TypeVar

import docx
import pymupdf
from dotenv import load_dotenv
from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from google import genai
from google.genai import types
from groq import Groq
from pydantic import BaseModel, Field

BASE_DIR = Path(__file__).resolve().parent
load_dotenv(BASE_DIR / ".env")

DB_PATH = BASE_DIR / "glide_tasks.db"
APP_NAME = "Glide AI"
GROQ_MODEL = "openai/gpt-oss-20b"
GEMINI_MODEL = "gemini-3.8-flash"
MAX_DOC_CONTEXT_CHARS = 24000

active_document: dict[str, Optional[str]] = {
    "name": None,
    "text": "",
}

PENDING_ACTION: Optional[dict] = None

_CONFIRM_PATTERN = re.compile(r"\b(?:yes|confirm|proceed|do it)\b", re.IGNORECASE)
_CANCEL_PATTERN = re.compile(
    r"\b(?:no|cancel|stop|never mind|nevermind)\b", re.IGNORECASE
)
_TASK_STOP_WORDS = {"task", "tasks", "the", "a", "an", "my", "please", "delete", "remove"}

ModelT = TypeVar("ModelT", bound=BaseModel)


class AssistRequest(BaseModel):
    text: str = Field(..., min_length=1, description="User spoken or typed query.")


class AssistModelOutput(BaseModel):
    reply: str = Field(
        description="Concise spoken audio response with no markdown symbols."
    )
    intent: Literal["add_task", "delete_task", "clear_completed", "none"] = Field(
        default="none",
        description="Detected user intent: 'add_task', 'delete_task', 'clear_completed', or 'none'.",
    )
    target_text: Optional[str] = Field(
        default=None,
        description="Task title for add_task or search text for delete_task; otherwise null.",
    )
    new_task: Optional[str] = Field(
        default=None,
        description="Optional short task title if the user asked to add or remember a task; otherwise null.",
    )


class CodeHelpRequest(BaseModel):
    question: str = Field(..., min_length=1, description="Debugging or code question.")
    code: Optional[str] = Field(
        default=None,
        description="Code snippet to inspect. Falls back to the active loaded document if empty.",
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
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    try:
        yield conn
    finally:
        conn.close()


def init_db() -> None:
    with get_db_connection() as conn:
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
        with pymupdf.open(stream=file_bytes, filetype="pdf") as pdf_doc:
            pages = [page.get_text() for page in pdf_doc]
        return "\n".join(pages).strip()

    if (
        ext == ".docx"
        or content_type
        == "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    ):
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


def _get_api_keys() -> tuple[str, str]:
    load_dotenv(BASE_DIR / ".env", override=True)
    gemini_key = os.getenv("GEMINI_API_KEY", "").strip()
    groq_key = os.getenv("GROQ_API_KEY", "").strip()
    return groq_key, gemini_key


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


def _parse_assist_output(raw_text: str) -> AssistModelOutput:
    data = _extract_json_dict(raw_text)
    reply = clean_for_speech(str(data.get("reply", "")))
    if not reply:
        raise ValueError("Model JSON returned an empty reply.")

    raw_intent = str(data.get("intent") or "none").strip().lower()
    if raw_intent not in ("add_task", "delete_task", "clear_completed", "none"):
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


def _call_groq_json(
    system_prompt: str,
    user_prompt: str,
    groq_key: str,
    parser,
    temperature: float = 0.3,
):
    client = Groq(api_key=groq_key)
    completion = client.chat.completions.create(
        model=GROQ_MODEL,
        messages=[
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        response_format={"type": "json_object"},
        temperature=temperature,
    )
    content = completion.choices[0].message.content or ""
    return parser(content)


def _call_gemini_json(
    system_prompt: str,
    user_prompt: str,
    gemini_key: str,
    schema_cls: type[ModelT],
    parser,
    temperature: float = 0.3,
):
    client = genai.Client(api_key=gemini_key)
    response = client.models.generate_content(
        model=GEMINI_MODEL,
        contents=user_prompt,
        config=types.GenerateContentConfig(
            system_instruction=system_prompt,
            response_mime_type="application/json",
            response_schema=schema_cls,
            temperature=temperature,
        ),
    )
    return parser(response.text or "")


def _call_groq_assist(
    system_prompt: str, user_prompt: str, groq_key: str
) -> AssistModelOutput:
    return _call_groq_json(
        system_prompt, user_prompt, groq_key, _parse_assist_output, temperature=0.4
    )


def _call_gemini_assist(
    system_prompt: str, user_prompt: str, gemini_key: str
) -> AssistModelOutput:
    return _call_gemini_json(
        system_prompt,
        user_prompt,
        gemini_key,
        AssistModelOutput,
        _parse_assist_output,
        temperature=0.4,
    )


def _call_groq_code_help(
    system_prompt: str, user_prompt: str, groq_key: str
) -> CodeHelpModelOutput:
    return _call_groq_json(
        system_prompt,
        user_prompt,
        groq_key,
        _parse_code_help_output,
        temperature=0.2,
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
    )


def _run_with_fallback(
    groq_fn,
    gemini_fn,
    system_prompt: str,
    user_prompt: str,
) -> tuple[object, str]:
    groq_key, gemini_key = _get_api_keys()
    if not groq_key and not gemini_key:
        raise HTTPException(
            status_code=503,
            detail="No API keys configured. Add GROQ_API_KEY or GEMINI_API_KEY to backend/.env.",
        )

    errors: list[str] = []
    if groq_key:
        try:
            return groq_fn(system_prompt, user_prompt, groq_key), f"groq:{GROQ_MODEL}"
        except Exception as exc:
            errors.append(f"Groq failed: {exc}")

    if gemini_key:
        try:
            return (
                gemini_fn(system_prompt, user_prompt, gemini_key),
                f"gemini:{GEMINI_MODEL}",
            )
        except Exception as exc:
            errors.append(f"Gemini failed: {exc}")

    raise HTTPException(
        status_code=503,
        detail="Unable to generate assistant response. " + " | ".join(errors),
    )


def _call_groq_text(system_prompt: str, user_prompt: str, groq_key: str) -> str:
    client = Groq(api_key=groq_key)
    completion = client.chat.completions.create(
        model=GROQ_MODEL,
        messages=[
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": user_prompt},
        ],
        temperature=0.3,
    )
    return clean_for_speech(completion.choices[0].message.content or "")


def _call_gemini_text(system_prompt: str, user_prompt: str, gemini_key: str) -> str:
    client = genai.Client(api_key=gemini_key)
    response = client.models.generate_content(
        model=GEMINI_MODEL,
        contents=user_prompt,
        config=types.GenerateContentConfig(
            system_instruction=system_prompt,
            temperature=0.3,
        ),
    )
    return clean_for_speech(response.text or "")


def summarize_document_for_speech(filename: str, text: str) -> str:
    groq_key, gemini_key = _get_api_keys()
    excerpt = text[:MAX_DOC_CONTEXT_CHARS]
    system_prompt = (
        "You are Glide AI, an assistant for blind and low-vision users. "
        "Summarize the provided document in exactly 3 concise sentences suitable for spoken audio. "
        "Do not use markdown symbols, bullet points, asterisks, hashtags, or formatting characters."
    )
    user_prompt = f"Document filename: {filename}\n\nDocument content:\n{excerpt}"

    if groq_key:
        try:
            summary = _call_groq_text(system_prompt, user_prompt, groq_key)
            if summary:
                return summary
        except Exception:
            pass

    if gemini_key:
        try:
            summary = _call_gemini_text(system_prompt, user_prompt, gemini_key)
            if summary:
                return summary
        except Exception:
            pass

    word_count = len(text.split())
    preview = clean_for_speech(text[:220])
    return (
        f"Loaded {filename} with about {word_count} words. "
        f"The document starts with: {preview}. "
        "Add your Groq or Gemini API key in the backend environment file for a full AI summary, or ask a question about it now."
    )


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

    tokens = [
        tok
        for tok in re.findall(r"[a-z0-9]+", query)
        if tok not in _TASK_STOP_WORDS and len(tok) > 1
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


def _stage_delete_task_confirmation(matched_tasks: list[dict]) -> dict:
    global PENDING_ACTION
    if len(matched_tasks) == 1:
        task = matched_tasks[0]
        target_label = task["title"]
        description = f"Delete task: {target_label}"
    else:
        titles = ", ".join(t["title"] for t in matched_tasks)
        target_label = f"{len(matched_tasks)} matching tasks"
        description = f"Delete {len(matched_tasks)} tasks: {titles}"

    PENDING_ACTION = {
        "type": "delete_task",
        "task_ids": [t["id"] for t in matched_tasks],
        "titles": [t["title"] for t in matched_tasks],
        "description": description,
    }
    reply = (
        f"Are you sure you want to delete {target_label}? "
        "Say confirm or tap Confirm to proceed, or say cancel."
    )
    return {
        "reply": reply,
        "requires_confirmation": True,
        "pending_description": description,
        "new_task": None,
        "task": None,
    }


def _stage_clear_completed_confirmation() -> dict:
    global PENDING_ACTION
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks WHERE completed = 1 ORDER BY id DESC"
        ).fetchall()

    if not rows:
        return {
            "reply": "There are no completed tasks to clear.",
            "requires_confirmation": False,
            "pending_description": None,
            "new_task": None,
            "task": None,
        }

    count = len(rows)
    noun = "task" if count == 1 else "tasks"
    description = f"Clear {count} completed {noun}"
    PENDING_ACTION = {
        "type": "clear_completed",
        "task_ids": [r["id"] for r in rows],
        "description": description,
    }
    reply = (
        f"Are you sure you want to delete {count} completed {noun}? "
        "Say confirm or tap Confirm to proceed, or say cancel."
    )
    return {
        "reply": reply,
        "requires_confirmation": True,
        "pending_description": description,
        "new_task": None,
        "task": None,
    }


def _execute_pending_action() -> dict:
    global PENDING_ACTION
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
    action_type = action["type"]
    task_ids: list[int] = action.get("task_ids", [])

    if not task_ids:
        return {
            "reply": "No matching tasks remained to update.",
            "requires_confirmation": False,
            "pending_description": None,
            "action_executed": False,
            "tasks_changed": False,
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
        noun = "task" if deleted_count == 1 else "tasks"
        reply = f"Cleared {deleted_count} completed {noun}."
    else:
        titles = action.get("titles", [])
        if deleted_count == 1 and len(titles) == 1:
            reply = f"Deleted task {titles[0]}."
        else:
            noun = "task" if deleted_count == 1 else "tasks"
            reply = f"Deleted {deleted_count} {noun}."

    return {
        "reply": reply,
        "requires_confirmation": False,
        "pending_description": None,
        "action_executed": True,
        "tasks_changed": True,
    }


def _cancel_pending_action() -> dict:
    global PENDING_ACTION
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

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/")
def root() -> dict:
    return {
        "status": "ok",
        "app": APP_NAME,
        "docs": "/docs",
    }


@app.get("/health")
def health_check() -> dict:
    return {
        "status": "ok",
        "app_name": APP_NAME,
        "active_document": active_document["name"],
        "pending_confirmation": PENDING_ACTION is not None,
        "pending_description": PENDING_ACTION["description"] if PENDING_ACTION else None,
    }


@app.get("/tasks")
def list_tasks() -> dict:
    with get_db_connection() as conn:
        rows = conn.execute(
            "SELECT id, title, completed, created_at FROM tasks ORDER BY id DESC"
        ).fetchall()
    return {"tasks": [row_to_task(row) for row in rows]}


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
    return _stage_delete_task_confirmation([row_to_task(row)])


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
    if PENDING_ACTION is not None:
        if _CANCEL_PATTERN.search(user_text):
            return _cancel_pending_action()
        if _CONFIRM_PATTERN.search(user_text):
            return _execute_pending_action()

    doc_name = active_document["name"]
    doc_text = active_document["text"] or ""

    system_prompt = (
        "You are Glide AI, a universal, blind-accessible voice assistant. "
        "Keep every answer concise, clear, and optimized for spoken text-to-speech audio. "
        "Never use markdown symbols such as asterisks, hashtags, backticks, underscores, or bullet lists. "
        "Always reply with a valid JSON object containing these keys: "
        '"reply" (concise spoken string), '
        '"intent" (one of "add_task", "delete_task", "clear_completed", or "none"), '
        '"target_text" (short task title for add_task, search text for delete_task, or null), and '
        '"new_task" (same short task title when intent is add_task, otherwise null). '
        "Never claim you already deleted a task; when the user asks to delete a task or clear completed tasks, "
        'set intent to "delete_task" or "clear_completed" and set target_text appropriately.'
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

    raw_result, provider_used = _run_with_fallback(
        _call_groq_assist,
        _call_gemini_assist,
        system_prompt,
        user_prompt,
    )
    result: AssistModelOutput = raw_result  # type: ignore[assignment]

    if result.intent == "delete_task":
        matched = _find_matching_tasks(result.target_text or user_text)
        if not matched:
            return {
                "reply": "I could not find a matching task to delete.",
                "requires_confirmation": False,
                "pending_description": None,
                "new_task": None,
                "task": None,
                "provider": provider_used,
            }
        staged = _stage_delete_task_confirmation(matched)
        staged["provider"] = provider_used
        return staged

    if result.intent == "clear_completed":
        staged = _stage_clear_completed_confirmation()
        staged["provider"] = provider_used
        return staged

    created_task = None
    task_title = result.new_task or (
        result.target_text if result.intent == "add_task" else None
    )
    if result.intent == "add_task" and task_title:
        with get_db_connection() as conn:
            cursor = conn.execute(
                "INSERT INTO tasks (title, completed) VALUES (?, 0)",
                (task_title,),
            )
            conn.commit()
            row = conn.execute(
                "SELECT id, title, completed, created_at FROM tasks WHERE id = ?",
                (cursor.lastrowid,),
            ).fetchone()
            if row is not None:
                created_task = row_to_task(row)

    return {
        "reply": result.reply,
        "intent": result.intent,
        "target_text": result.target_text,
        "new_task": task_title if created_task else None,
        "task": created_task,
        "requires_confirmation": False,
        "pending_description": None,
        "tasks_changed": created_task is not None,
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
        code_input = (active_document["text"] or "").strip()
        source_name = active_document["name"] or "active document"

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
async def upload_document(file: UploadFile = File(...)) -> dict:
    file_bytes = await file.read()
    if not file_bytes:
        raise HTTPException(status_code=400, detail="Uploaded document is empty.")

    filename = Path(file.filename or "document.txt").name
    extracted_text = extract_document_text(file_bytes, filename, file.content_type)
    if not extracted_text:
        raise HTTPException(
            status_code=400,
            detail="No readable text could be extracted from that file.",
        )

    active_document["name"] = filename
    active_document["text"] = extracted_text

    summary = summarize_document_for_speech(filename, extracted_text)
    return {
        "document_name": filename,
        "char_count": len(extracted_text),
        "summary": summary,
        "reply": summary,
    }


@app.delete("/document")
def clear_document() -> dict:
    active_document["name"] = None
    active_document["text"] = ""
    return {
        "status": "cleared",
        "active_document": None,
        "reply": "Active document removed.",
    }


@app.post("/vision")
async def analyze_vision(
    file: UploadFile = File(...),
    mode: str = Form("scene"),
) -> dict:
    normalized_mode = mode.strip().lower()
    if normalized_mode not in ("scene", "ocr"):
        raise HTTPException(
            status_code=400,
            detail="Mode must be either 'scene' or 'ocr'.",
        )

    image_bytes = await file.read()
    if not image_bytes:
        raise HTTPException(status_code=400, detail="Uploaded image is empty.")

    _, gemini_key = _get_api_keys()
    if not gemini_key:
        raise HTTPException(
            status_code=503,
            detail="GEMINI_API_KEY is not configured in backend/.env.",
        )

    mime_type = detect_image_mime_type(image_bytes, file.filename, file.content_type)

    if normalized_mode == "scene":
        prompt = (
            "Describe this image for a blind or low-vision user in clear, concise spoken sentences. "
            "Mention the setting, main objects, people, spatial layout using left, center, and right, "
            "any obstacles or hazards, and important details. Do not use any markdown symbols or bullet points."
        )
    else:
        prompt = (
            "Read all visible text in this image accurately in natural reading order for spoken audio. "
            "Output plain speech with normal punctuation and no markdown symbols, asterisks, or formatting. "
            "If there is no readable text in the image, state that clearly."
        )

    try:
        client = genai.Client(api_key=gemini_key)
        response = client.models.generate_content(
            model=GEMINI_MODEL,
            contents=[
                prompt,
                types.Part.from_bytes(data=image_bytes, mime_type=mime_type),
            ],
            config=types.GenerateContentConfig(temperature=0.2),
        )
    except Exception as exc:
        raise HTTPException(status_code=503, detail=f"Gemini vision failed: {exc}") from exc

    reply_text = clean_for_speech(response.text or "")
    if not reply_text:
        reply_text = "I could not detect anything clear in that image."

    return {
        "mode": normalized_mode,
        "mime_type": mime_type,
        "reply": reply_text,
    }
