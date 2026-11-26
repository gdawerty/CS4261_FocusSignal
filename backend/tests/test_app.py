import unittest
from unittest.mock import Mock, patch
from app import create_app


class APITests(unittest.TestCase):
    def setUp(self):
        self.app = create_app({"TESTING": True, "SUPABASE_URL": "https://example.supabase.co",
                               "SUPABASE_SERVER_KEY": "server-test-key", "DASHBOARD_API_TOKEN": "test-token",
                               "DASHBOARD_ORIGIN": "https://dashboard.example"})
        self.client = self.app.test_client()
        self.auth = {"Authorization": "Bearer test-token"}

    def test_health_is_not_database_readiness(self):
        client = create_app({"SUPABASE_URL": "", "SUPABASE_SERVER_KEY": ""}).test_client()
        self.assertEqual(client.get("/health").json, {"service": "FocusSignal", "status": "ok"})

    @patch("app.requests.get")
    def test_auth_required_before_database_request(self, get):
        self.assertEqual(self.client.get("/api/sessions").status_code, 401)
        get.assert_not_called()

    def test_missing_token_fails_closed(self):
        self.app.config["DASHBOARD_API_TOKEN"] = ""
        self.assertEqual(self.client.get("/api/sessions", headers=self.auth).status_code, 503)

    def test_missing_database_configuration(self):
        self.app.config["SUPABASE_SERVER_KEY"] = ""
        self.assertEqual(self.client.get("/api/sessions", headers=self.auth).status_code, 503)

    @patch("app.requests.get")
    def test_summary_matches_existing_table_and_excludes_payload(self, get):
        get.return_value = Mock(status_code=200)
        get.return_value.json.return_value = [{"id": "session-1", "attempt_count": 3,
                                              "session_data": {"token": "private"}}]
        response = self.client.get("/api/sessions?condition=everyOpen&limit=10&offset=2", headers=self.auth)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json["sessions"][0]["attempt_count"], 3)
        self.assertNotIn("session_data", response.json["sessions"][0])
        self.assertEqual(get.call_args.kwargs["params"]["experiment_condition"], "eq.everyOpen")
        self.assertEqual(get.call_args.kwargs["params"]["offset"], "2")

    @patch("app.requests.get")
    def test_upstream_errors_do_not_leak_secrets(self, get):
        get.return_value = Mock(status_code=403, text="sensitive upstream message")
        response = self.client.get("/api/sessions", headers=self.auth)
        self.assertEqual(response.status_code, 502)
        self.assertEqual(response.json, {"error": "database_unavailable"})

    def test_invalid_parameters(self):
        for query in ["limit=0", "limit=101", "offset=-1", "limit=abc", "condition=invalid"]:
            self.assertEqual(self.client.get("/api/sessions?" + query, headers=self.auth).status_code, 400)

    def test_cors_only_allows_configured_origin(self):
        response = self.client.options("/api/sessions", headers={"Origin": "https://dashboard.example"})
        self.assertEqual(response.headers["Access-Control-Allow-Origin"], "https://dashboard.example")
        response = self.client.options("/api/sessions", headers={"Origin": "https://other.example"})
        self.assertNotIn("Access-Control-Allow-Origin", response.headers)


if __name__ == "__main__":
    unittest.main()
