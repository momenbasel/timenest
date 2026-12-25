import os
import secrets
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from fastapi.testclient import TestClient

with patch.dict(os.environ, ADMIN_PASSWORD=secrets.token_urlsafe(), SESSION_SECRET=secrets.token_urlsafe()):
    from web.app import main
    from web.app.auth import require_login
    from web.app.samba_mgr import SambaManager, TimeNestUser


class DashboardTests(unittest.TestCase):
    def setUp(self):
        main.app.dependency_overrides[require_login] = lambda: "test"
        self.addCleanup(main.app.dependency_overrides.pop, require_login)
        self.client = TestClient(main.app)
        self.addCleanup(self.client.close)
        self.users = self.enterContext(patch.object(SambaManager, "list_users", return_value=[]))
        self.command = self.enterContext(patch.object(SambaManager, "_exec", return_value=""))
        self.enterContext(patch.object(main.disks, "usage", return_value=None))

    def test_quota_filter(self):
        gb = 1024**3
        self.users.return_value = [
            TimeNestUser("below", 100, Path(), 90 * gb - 1, None),
            TimeNestUser("boundary", 100, Path(), 90 * gb, None),
            TimeNestUser("unknown", 0, Path(), 50 * gb, None),
            TimeNestUser("exceeded", 100, Path(), 120 * gb, None),
        ]
        all_targets = self.client.get("/").text
        self.assertIn("Quota unknown", all_targets)
        self.assertIn("89%", all_targets)
        self.assertIn("120% · Limit reached", all_targets)
        self.assertIn("width: 100%", all_targets)
        filtered = self.client.get("/?quota=near").text
        self.assertNotIn("below", filtered)
        self.assertNotIn("unknown", filtered)
        self.assertLess(filtered.index("exceeded"), filtered.index("boundary"))
        self.assertIn("90% · Near limit", filtered)

    def test_empty_filter(self):
        self.assertIn("No targets at 90%", self.client.get("/?quota=near").text)
        self.assertIn("No users yet", self.client.get("/").text)

    def test_invalid_quota(self):
        with TemporaryDirectory() as tmp:
            conf = Path(tmp) / "test.conf"
            conf.write_text("fruit:time machine max size = invalid")
            self.assertEqual(SambaManager._parse_quota(conf), 0)

    def test_unavailable_is_distinct_from_idle(self):
        self.assertIn("No active connections", self.client.get("/").text)
        self.command.side_effect = RuntimeError("unavailable")
        result = self.client.get("/").text
        self.assertIn("Status unavailable", result)
        self.assertNotIn("Samba online", result)
        self.assertNotIn("No active connections", result)
        with patch.object(main.settings, "enable_metrics", True):
            self.assertIn("timenest_sessions_active NaN", self.client.get("/metrics").text)

    def test_session(self):
        self.command.return_value = "123 sam users studio (192.0.2.1) SMB3"
        page = self.client.get("/").text
        self.assertIn("Samba online", page)
        self.assertIn("studio (192.0.2.1)", page)
