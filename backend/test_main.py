import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

import backend.main as glide_main


class GlideBackendTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmpdir = tempfile.TemporaryDirectory()
        self._orig_db_path = glide_main.DB_PATH
        glide_main.DB_PATH = Path(self._tmpdir.name) / "test_glide.db"
        glide_main.init_db()
        glide_main._set_active_document(None, "")
        glide_main._cancel_pending_action()
        glide_main._gemini_model_cooldown_until.clear()
        glide_main._gemini_thinking_unsupported.clear()
        glide_main._provider_cooldown_until.clear()
        self.client = TestClient(glide_main.app)

    def tearDown(self) -> None:
        glide_main.DB_PATH = self._orig_db_path
        glide_main._set_active_document(None, "")
        glide_main._cancel_pending_action()
        glide_main._gemini_model_cooldown_until.clear()
        glide_main._gemini_thinking_unsupported.clear()
        glide_main._provider_cooldown_until.clear()
        self._tmpdir.cleanup()

    def test_health_and_document_endpoints(self) -> None:
        res = self.client.get("/health")
        self.assertEqual(res.status_code, 200)
        body = res.json()
        self.assertEqual(body["status"], "ok")
        self.assertIn("ai_configured", body)
        self.assertIn("groq", body["ai_configured"])
        self.assertIn("gemini", body["ai_configured"])
        self.assertIn("deepseek", body["ai_configured"])
        self.assertEqual(body["task_counts"], {"total": 0, "active": 0, "completed": 0})

        doc_res = self.client.get("/document")
        self.assertEqual(doc_res.status_code, 200)
        self.assertIsNone(doc_res.json()["active_document"])

    def test_task_crud_and_instant_delete_flow(self) -> None:
        create_res = self.client.post("/tasks", json={"title": "Buy groceries"})
        self.assertEqual(create_res.status_code, 201)
        task = create_res.json()["task"]
        self.assertEqual(task["title"], "Buy groceries")
        self.assertFalse(task["completed"])

        # Immediate delete via POST /request-delete (no confirmation)
        req_del = self.client.post(f"/tasks/{task['id']}/request-delete")
        self.assertEqual(req_del.status_code, 200)
        self.assertFalse(req_del.json()["requires_confirmation"])
        self.assertTrue(req_del.json()["action_executed"])
        self.assertEqual(len(self.client.get("/tasks").json()["tasks"]), 0)

        # Create one completed and one active task, then clear completed immediately
        done_task = self.client.post("/tasks", json={"title": "Old task"}).json()["task"]
        active_task = self.client.post("/tasks", json={"title": "Keep me"}).json()["task"]
        self.client.post(f"/tasks/{done_task['id']}/toggle")

        clear_res = self.client.post("/tasks/request-clear-completed")
        self.assertEqual(clear_res.status_code, 200)
        self.assertFalse(clear_res.json()["requires_confirmation"])
        self.assertTrue(clear_res.json()["action_executed"])
        remaining = self.client.get("/tasks").json()["tasks"]
        self.assertEqual(len(remaining), 1)
        self.assertEqual(remaining[0]["id"], active_task["id"])

        # Direct REST DELETE /tasks/{id}
        del_res = self.client.delete(f"/tasks/{active_task['id']}")
        self.assertEqual(del_res.status_code, 200)
        self.assertTrue(del_res.json()["action_executed"])
        self.assertEqual(len(self.client.get("/tasks").json()["tasks"]), 0)

    def test_gemini_is_primary_provider_with_groq_fallback(self) -> None:
        calls: list[str] = []

        def fake_gemini(_sys: str, _usr: str, _key: str):
            calls.append("gemini")
            return glide_main.AssistModelOutput(reply="Hi from Gemini!", intent="none")

        def fake_deepseek(_sys: str, _usr: str, _key: str):
            calls.append("deepseek")
            return glide_main.AssistModelOutput(reply="Hi from DeepSeek!", intent="none")

        def fake_groq(_sys: str, _usr: str, _key: str):
            calls.append("groq")
            return glide_main.AssistModelOutput(reply="Hi from Groq!", intent="none")

        with patch.object(
            glide_main, "_get_api_keys", return_value=("g-key", "gem-key", "ds-key")
        ):
            result, provider = glide_main._run_with_fallback(
                fake_groq, fake_gemini, "sys", "hello", deepseek_fn=fake_deepseek
            )
            self.assertEqual(calls, ["gemini"])
            self.assertTrue(provider.startswith("gemini:"))
            self.assertEqual(result.reply, "Hi from Gemini!")

            # Explicit DeepSeek selection routes to DeepSeek first
            calls.clear()
            result_ds, provider_ds = glide_main._run_with_fallback(
                fake_groq,
                fake_gemini,
                "sys",
                "hello",
                deepseek_fn=fake_deepseek,
                preferred_provider="deepseek",
            )
            self.assertEqual(calls, ["deepseek"])
            self.assertTrue(provider_ds.startswith("deepseek:"))
            self.assertEqual(result_ds.reply, "Hi from DeepSeek!")

            # When Gemini fails, auto falls back to DeepSeek then Groq
            calls.clear()

            def failing_gemini(_sys: str, _usr: str, _key: str):
                calls.append("gemini")
                raise RuntimeError("boom")

            def failing_deepseek(_sys: str, _usr: str, _key: str):
                calls.append("deepseek")
                raise RuntimeError("ds boom")

            result2, provider2 = glide_main._run_with_fallback(
                fake_groq, failing_gemini, "sys", "hello", deepseek_fn=failing_deepseek
            )
            self.assertEqual(calls, ["gemini", "deepseek", "groq"])
            self.assertTrue(provider2.startswith("groq:"))
            self.assertEqual(result2.reply, "Hi from Groq!")

        # Missing DEEPSEEK_API_KEY raises clear 503 when explicitly selected
        with patch.object(
            glide_main, "_get_api_keys", return_value=("g-key", "gem-key", "")
        ):
            with self.assertRaises(glide_main.HTTPException) as ctx:
                glide_main._run_with_fallback(
                    fake_groq,
                    fake_gemini,
                    "sys",
                    "hello",
                    deepseek_fn=fake_deepseek,
                    preferred_provider="deepseek",
                )
            self.assertEqual(ctx.exception.status_code, 503)
            self.assertIn("DEEPSEEK_API_KEY", ctx.exception.detail)

    def test_assist_delete_task_executes_immediately(self) -> None:
        self.client.post("/tasks", json={"title": "Call mom"})
        mocked = glide_main.AssistModelOutput(
            reply="Deleting Call mom.",
            intent="delete_task",
            target_text="Call mom",
        )
        with patch.object(
            glide_main,
            "_run_with_fallback",
            return_value=(mocked, "gemini:gemini-3.5-flash-lite"),
        ):
            res = self.client.post("/assist", json={"text": "delete call mom"})
        self.assertEqual(res.status_code, 200)
        body = res.json()
        self.assertFalse(body["requires_confirmation"])
        self.assertTrue(body["action_executed"])
        self.assertTrue(body["tasks_changed"])
        self.assertEqual(len(self.client.get("/tasks").json()["tasks"]), 0)

    def test_gemini_assist_plain_fallback_uses_non_json_prompt(self) -> None:
        seen_prompts: list[str] = []

        def fake_text(sys_prompt: str, _usr_prompt: str, _key: str, **_kwargs) -> str:
            seen_prompts.append(sys_prompt)
            return "Hello there, how can I help you today?"

        with (
            patch.object(glide_main, "_generate_gemini_content", side_effect=RuntimeError("json err")),
            patch.object(glide_main, "_call_gemini_text", side_effect=fake_text),
        ):
            out = glide_main._call_gemini_assist(
                "Return valid JSON object with keys reply, intent",
                "User request: hi",
                "fake-key",
            )
        self.assertEqual(out.reply, "Hello there, how can I help you today?")
        self.assertEqual(out.intent, "none")
        self.assertTrue(len(seen_prompts) == 1)
        self.assertIn("Never return JSON", seen_prompts[0])
        self.assertNotIn("{", out.reply)

    def test_corrupted_pdf_returns_400(self) -> None:
        res = self.client.post(
            "/document",
            files={"file": ("broken.pdf", b"not a valid pdf", "application/pdf")},
        )
        self.assertEqual(res.status_code, 400)
        self.assertIn("PDF", res.json()["detail"])

    def test_clean_for_speech_and_cancel_pattern(self) -> None:
        cleaned = glide_main.clean_for_speech("**Hello** `world`\n- item one")
        self.assertNotIn("*", cleaned)
        self.assertNotIn("`", cleaned)
        self.assertTrue(glide_main._CANCEL_PATTERN.search("no, stop"))
        self.assertTrue(glide_main._CANCEL_PATTERN.search("don't delete it"))
        self.assertTrue(glide_main._CONFIRM_PATTERN.search("yes, confirm"))

    def test_create_task_rejects_blank_title(self) -> None:
        res = self.client.post("/tasks", json={"title": "   "})
        self.assertEqual(res.status_code, 400)

    def test_malayalam_assist_prompt_task_match_and_clean_speech(self) -> None:
        # clean_for_speech preserves Malayalam Unicode script intact
        ml_text = "**നമസ്കാരം** `സുഹൃത്തേ`, എങ്ങനെ സഹായിക്കാം?"
        cleaned = glide_main.clean_for_speech(ml_text)
        self.assertEqual(cleaned, "നമസ്കാരം സുഹൃത്തേ, എങ്ങനെ സഹായിക്കാം?")

        # Language normalization and auto-detection
        self.assertEqual(glide_main._resolve_response_language("ml-IN", "hello"), "ml-IN")
        self.assertEqual(glide_main._resolve_response_language("en-US", "സുഖമാണോ"), "ml-IN")
        self.assertEqual(glide_main._resolve_response_language("en-US", "hello"), "en-US")
        self.assertEqual(glide_main._resolve_response_language("auto", "hello"), "auto")
        self.assertEqual(glide_main._resolve_response_language("auto", "സുഖമാണോ"), "ml-IN")

        # Malayalam task creation and Unicode matching deletion
        self.client.post("/tasks", json={"title": "ചായ കുടിക്കാൻ"})
        matched = glide_main._find_matching_tasks("ചായ")
        self.assertEqual(len(matched), 1)
        self.assertEqual(matched[0]["title"], "ചായ കുടിക്കാൻ")

        captured: dict = {}

        def fake_run(_groq, _gemini, sys_prompt, _usr_prompt, **_kwargs):
            captured["sys_prompt"] = sys_prompt
            return (
                glide_main.AssistModelOutput(
                    reply="ചായ കുടിക്കാൻ എന്ന ടാസ്ക് ഡിലീറ്റ് ചെയ്തു.",
                    intent="delete_task",
                    target_text="ചായ",
                ),
                "gemini:gemini-3.5-flash-lite",
            )

        with patch.object(glide_main, "_run_with_fallback", side_effect=fake_run):
            res = self.client.post(
                "/assist",
                json={"text": "ചായ ടാസ്ക് ഡിലീറ്റ് ചെയ്യൂ", "language": "ml-IN"},
            )
        self.assertEqual(res.status_code, 200)
        body = res.json()
        self.assertEqual(body["language"], "ml-IN")
        self.assertTrue(body["action_executed"])
        self.assertIn("Malayalam", captured["sys_prompt"])
        self.assertIn("മലയാളം", body["reply"] + captured["sys_prompt"])
        self.assertEqual(len(self.client.get("/tasks").json()["tasks"]), 0)

        # Health advertises ml-IN support
        self.assertIn("ml-IN", self.client.get("/health").json()["languages"])

        # Auto mode with Malayalam-script input but English reply tags language as en-US
        with patch.object(
            glide_main,
            "_run_with_fallback",
            return_value=(
                glide_main.AssistModelOutput(
                    reply="The capital of France is Paris.", intent="none"
                ),
                "gemini:gemini-3.5-flash-lite",
            ),
        ):
            auto_en = self.client.post(
                "/assist",
                json={"text": "വാട്ട് ഈസ് ദി ക്യാപിറ്റൽ ഓഫ് ഫ്രാൻസ്", "language": "auto"},
            )
        self.assertEqual(auto_en.status_code, 200)
        self.assertEqual(auto_en.json()["language"], "en-US")

    def test_device_actions_deterministic_and_url_safety(self) -> None:
        # Instant fast path (no LLM call needed)
        with patch.object(glide_main, "_run_with_fallback") as mock_llm:
            yt = self.client.post("/assist", json={"text": "open youtube"}).json()
            self.assertEqual(yt["client_action"]["type"], "open_youtube")
            self.assertEqual(yt["client_action"]["url"], "https://www.youtube.com")

            yt_q = self.client.post(
                "/assist", json={"text": "play malayalam songs on youtube"}
            ).json()
            self.assertEqual(yt_q["client_action"]["type"], "open_youtube")
            self.assertIn("search_query=malayalam+songs", yt_q["client_action"]["url"])

            maps = self.client.post(
                "/assist", json={"text": "navigate to Kozhikode"}
            ).json()
            self.assertEqual(maps["client_action"]["type"], "open_maps")
            self.assertIn("query=kozhikode", maps["client_action"]["url"].lower())

            call_res = self.client.post(
                "/assist", json={"text": "call +91 98765 43210"}
            ).json()
            self.assertEqual(call_res["client_action"]["type"], "open_dialer")
            self.assertEqual(call_res["client_action"]["url"], "tel:+919876543210")

            cam = self.client.post("/assist", json={"text": "open camera"}).json()
            self.assertEqual(cam["client_action"]["type"], "open_camera_scene")
            self.assertIsNone(cam["client_action"]["url"])

            ml_yt = self.client.post(
                "/assist", json={"text": "യൂട്യൂബ് തുറക്കൂ", "language": "ml-IN"}
            ).json()
            self.assertEqual(ml_yt["client_action"]["type"], "open_youtube")
            self.assertEqual(ml_yt["language"], "ml-IN")

            mock_llm.assert_not_called()

        # Sanitizer strips non-digit injection characters
        built_tel = glide_main._build_client_action("open_dialer", "123;rm -rf /")
        self.assertEqual(built_tel["url"], "tel:123")

        # "show <place> on maps" works and bare "play a game" does not hijack to YouTube
        show_maps = glide_main._match_quick_device_action("show Kozhikode on maps", is_ml=False)
        self.assertIsNotNone(show_maps)
        self.assertEqual(show_maps[1]["type"], "open_maps")
        self.assertIn("query=kozhikode", show_maps[1]["url"].lower())
        self.assertIsNone(glide_main._match_quick_device_action("play a game with me", is_ml=False))

        # HEAD probes and favicon.ico return clean non-error statuses
        self.assertEqual(self.client.head("/").status_code, 200)
        self.assertEqual(self.client.head("/health").status_code, 200)
        self.assertEqual(self.client.get("/favicon.ico").status_code, 204)

        # Unknown/unsafe LLM actions are strictly rejected
        parsed_unsafe = glide_main._parse_assist_output(
            '{"reply":"Trying","intent":"device_action","action":"run_shell","target_text":"whoami"}'
        )
        self.assertEqual(parsed_unsafe.intent, "none")
        self.assertIsNone(parsed_unsafe.action)
        self.assertIsNone(glide_main._build_client_action("run_shell", "whoami"))

    def test_cooldowns_skip_depleted_provider_and_rate_limited_model(self) -> None:
        calls: list[str] = []

        def deepseek_402(_sys: str, _usr: str, _key: str):
            calls.append("deepseek")
            raise RuntimeError("HTTP 402: insufficient_balance_error")

        def ok_gemini(_sys: str, _usr: str, _key: str):
            calls.append("gemini")
            return glide_main.AssistModelOutput(reply="Hello from Gemini!", intent="none")

        def ok_groq(_sys: str, _usr: str, _key: str):
            calls.append("groq")
            return glide_main.AssistModelOutput(reply="Hello from Groq!", intent="none")

        with patch.object(
            glide_main, "_get_api_keys", return_value=("g-key", "gem-key", "ds-key")
        ):
            _, used1 = glide_main._run_with_fallback(
                ok_groq,
                ok_gemini,
                "sys",
                "hi",
                deepseek_fn=deepseek_402,
                preferred_provider="deepseek",
            )
            self.assertEqual(calls, ["deepseek", "gemini"])
            self.assertTrue(used1.startswith("gemini:"))

            # Second call skips DeepSeek immediately (cooled down after 402)
            calls.clear()
            _, used2 = glide_main._run_with_fallback(
                ok_groq,
                ok_gemini,
                "sys",
                "hi",
                deepseek_fn=deepseek_402,
                preferred_provider="deepseek",
            )
            self.assertEqual(calls, ["gemini"])
            self.assertTrue(used2.startswith("gemini:"))

        # Gemini 400 on thinking_config remembers unsupported model & 429 cools it down
        seen_calls: list[tuple[str, bool]] = []

        class FakeModels:
            def generate_content(self, *, model, contents, config):
                has_tc = config.thinking_config is not None
                seen_calls.append((model, has_tc))
                if model == "gemini-3.8-flash" and has_tc:
                    raise RuntimeError("400 INVALID_ARGUMENT: thinking not supported")
                if model == "gemini-3.8-flash":
                    raise RuntimeError(
                        "429 RESOURCE_EXHAUSTED retryDelay: '13879s'"
                    )
                return type("Resp", (), {"text": "ok"})()

        class FakeClient:
            models = FakeModels()

        with (
            patch.object(glide_main, "GEMINI_MODEL", "gemini-3.8-flash"),
            patch.object(glide_main, "_get_gemini_client", return_value=FakeClient()),
        ):
            _, model1 = glide_main._generate_gemini_content(
                "gem-key",
                "hi",
                glide_main.types.GenerateContentConfig(temperature=0.3),
                fast_thinking=True,
            )
            self.assertEqual(model1, "gemini-3.5-flash-lite")
            self.assertEqual(
                seen_calls,
                [
                    ("gemini-3.8-flash", True),
                    ("gemini-3.8-flash", False),
                    ("gemini-3.5-flash-lite", True),
                ],
            )
            self.assertIn("gemini-3.8-flash", glide_main._gemini_thinking_unsupported)

            seen_calls.clear()
            _, model2 = glide_main._generate_gemini_content(
                "gem-key",
                "hi again",
                glide_main.types.GenerateContentConfig(temperature=0.3),
                fast_thinking=True,
            )
            self.assertEqual(model2, "gemini-3.5-flash-lite")
            self.assertEqual(seen_calls, [("gemini-3.5-flash-lite", True)])


if __name__ == "__main__":
    unittest.main()
