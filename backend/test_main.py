import tempfile
import unittest
from pathlib import Path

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
        self.client = TestClient(glide_main.app)

    def tearDown(self) -> None:
        glide_main.DB_PATH = self._orig_db_path
        glide_main._set_active_document(None, "")
        glide_main._cancel_pending_action()
        self._tmpdir.cleanup()

    def test_health_and_document_endpoints(self) -> None:
        res = self.client.get("/health")
        self.assertEqual(res.status_code, 200)
        body = res.json()
        self.assertEqual(body["status"], "ok")
        self.assertIn("ai_configured", body)
        self.assertIn("groq", body["ai_configured"])
        self.assertIn("gemini", body["ai_configured"])
        self.assertEqual(body["task_counts"], {"total": 0, "active": 0, "completed": 0})

        doc_res = self.client.get("/document")
        self.assertEqual(doc_res.status_code, 200)
        self.assertIsNone(doc_res.json()["active_document"])

    def test_task_crud_and_guarded_delete_flow(self) -> None:
        create_res = self.client.post("/tasks", json={"title": "Buy groceries"})
        self.assertEqual(create_res.status_code, 201)
        task = create_res.json()["task"]
        self.assertEqual(task["title"], "Buy groceries")
        self.assertFalse(task["completed"])

        list_res = self.client.get("/tasks")
        self.assertEqual(len(list_res.json()["tasks"]), 1)

        toggle_res = self.client.post(f"/tasks/{task['id']}/toggle")
        self.assertEqual(toggle_res.status_code, 200)
        self.assertTrue(toggle_res.json()["task"]["completed"])

        # Request delete -> does not delete until confirmed
        req_del = self.client.post(f"/tasks/{task['id']}/request-delete")
        self.assertEqual(req_del.status_code, 200)
        self.assertTrue(req_del.json()["requires_confirmation"])
        self.assertEqual(len(self.client.get("/tasks").json()["tasks"]), 1)

        # Deterministic cancel guardrail via /assist ("don't do it")
        cancel_res = self.client.post("/assist", json={"text": "don't do it"})
        self.assertEqual(cancel_res.status_code, 200)
        self.assertFalse(cancel_res.json()["action_executed"])
        self.assertEqual(len(self.client.get("/tasks").json()["tasks"]), 1)

        # Clear completed flow -> confirm deletes completed task
        clear_req = self.client.post("/tasks/request-clear-completed")
        self.assertEqual(clear_req.status_code, 200)
        self.assertTrue(clear_req.json()["requires_confirmation"])

        confirm_res = self.client.post("/confirm")
        self.assertEqual(confirm_res.status_code, 200)
        self.assertTrue(confirm_res.json()["action_executed"])
        self.assertEqual(len(self.client.get("/tasks").json()["tasks"]), 0)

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


if __name__ == "__main__":
    unittest.main()
