"""Azure dashboard API over the existing iPhone focus_sessions table."""
import hmac
import os
from urllib.parse import urlparse

import requests
from flask import Flask, jsonify, request


def create_app(config=None):
    app = Flask(__name__)
    app.config.from_mapping(
        SUPABASE_URL=os.getenv("SUPABASE_URL", "").rstrip("/"),
        SUPABASE_SERVER_KEY=os.getenv("SUPABASE_SERVER_KEY", ""),
        DASHBOARD_API_TOKEN=os.getenv("DASHBOARD_API_TOKEN", ""),
        DASHBOARD_ORIGIN=os.getenv("DASHBOARD_ORIGIN", ""),
    )
    if config:
        app.config.update(config)

    @app.after_request
    def headers(response):
        response.headers["Cache-Control"] = "no-store"
        response.headers["X-Content-Type-Options"] = "nosniff"
        origin = app.config["DASHBOARD_ORIGIN"]
        if origin and request.headers.get("Origin") == origin:
            response.headers["Access-Control-Allow-Origin"] = origin
            response.headers["Vary"] = "Origin"
            response.headers["Access-Control-Allow-Headers"] = "Authorization, Content-Type"
            response.headers["Access-Control-Allow-Methods"] = "GET, OPTIONS"
        return response

    @app.get("/health")
    def health():
        # Process liveness only: never implies a successful database connection.
        return jsonify(service="FocusSignal", status="ok")

    @app.route("/api/sessions", methods=["GET", "OPTIONS"])
    def sessions():
        if request.method == "OPTIONS":
            return "", 204
        token = app.config["DASHBOARD_API_TOKEN"]
        if not token:
            return jsonify(error="dashboard_access_not_configured"), 503
        provided = request.headers.get("Authorization", "")
        if not hmac.compare_digest(provided.encode(), ("Bearer " + token).encode()):
            return jsonify(error="unauthorized"), 401
        url = app.config["SUPABASE_URL"]
        key = app.config["SUPABASE_SERVER_KEY"]
        if urlparse(url).scheme != "https" or not urlparse(url).hostname or not key:
            return jsonify(error="database_not_configured"), 503
        try:
            limit = int(request.args.get("limit", "100"))
            offset = int(request.args.get("offset", "0"))
            if not 1 <= limit <= 100 or offset < 0:
                raise ValueError
        except ValueError:
            return jsonify(error="invalid_pagination"), 400
        params = {
            "select": "id,participant_code,mode,experiment_condition,started_at,ended_at,status,attempt_count,unlock_count",
            "order": "started_at.desc,id.desc",
            "limit": str(limit), "offset": str(offset),
        }
        condition = request.args.get("condition")
        if condition:
            if condition not in {"everyOpen", "behaviorTriggered"}:
                return jsonify(error="invalid_condition"), 400
            params["experiment_condition"] = "eq." + condition
        try:
            result = requests.get(
                url + "/rest/v1/focus_sessions", params=params,
                headers={"apikey": key, "Authorization": "Bearer " + key},
                timeout=(5, 15), allow_redirects=False,
            )
            if result.status_code != 200:
                app.logger.warning("Supabase read failed: HTTP %s", result.status_code)
                return jsonify(error="database_unavailable"), 502
            rows = result.json()
            if not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
                raise ValueError("Unexpected database response")
        except (requests.RequestException, ValueError):
            app.logger.warning("Supabase request failed")
            return jsonify(error="database_unavailable"), 502
        # Defense in depth: never expose full session_data or application tokens.
        fields = params["select"].split(",")
        return jsonify(sessions=[{k: row.get(k) for k in fields} for row in rows],
                       limit=limit, offset=offset)

    return app
