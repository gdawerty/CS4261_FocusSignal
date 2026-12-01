"""All study data travels through this authenticated Azure API."""
import os
from datetime import datetime
from uuid import UUID
import requests
from flask import Flask, jsonify, request, g
from pydantic import ValidationError
from schema import Upload, metrics

class UpstreamError(Exception):
    pass


def create_app(config=None):
    app = Flask(__name__)
    app.config.from_mapping(MAX_CONTENT_LENGTH=2*1024*1024,
        **{k: os.getenv(k, '') for k in ['SUPABASE_URL','SUPABASE_SERVER_KEY','SUPABASE_PUBLISHABLE_KEY','ADMIN_USER_IDS','DASHBOARD_ORIGIN']})
    if config:
        app.config.update(config)

    def upstream(path, method='GET', token=None, **kwargs):
        url = app.config['SUPABASE_URL'].rstrip('/')
        key = app.config['SUPABASE_SERVER_KEY']
        if not url.startswith('https://') or not key:
            raise UpstreamError()
        headers = {'apikey': key, 'Authorization': 'Bearer '+(token or key)}
        try:
            r = requests.request(method, url+path, headers=headers, timeout=(5,15), allow_redirects=False, **kwargs)
            return r
        except requests.RequestException:
            raise UpstreamError() from None

    @app.errorhandler(UpstreamError)
    def unavailable(_):
        return jsonify(error='upstream_unavailable'), 503

    @app.before_request
    def authenticate():
        if not request.path.startswith('/api/') or request.method == 'OPTIONS':
            return None
        value = request.headers.get('Authorization','')
        if not value.startswith('Bearer ') or len(value) > 16384:
            return jsonify(error='unauthorized'), 401
        r = upstream('/auth/v1/user', token=value[7:])
        if r.status_code in (401,403):
            return jsonify(error='unauthorized'), 401
        if r.status_code != 200:
            raise UpstreamError()
        try:
            user = r.json()
            g.user_id = str(UUID(user['id']))
            if user.get('is_anonymous'):
                return jsonify(error='account_required'), 403
        except (ValueError, KeyError, TypeError):
            return jsonify(error='unauthorized'), 401
        g.admin = g.user_id in {x.strip() for x in app.config['ADMIN_USER_IDS'].split(',') if x.strip()}
        if request.path.startswith('/api/admin/') and not g.admin:
            return jsonify(error='admin_required'), 403

    @app.after_request
    def headers(r):
        r.headers['Cache-Control'] = 'no-store'
        r.headers['X-Content-Type-Options'] = 'nosniff'
        r.headers['Referrer-Policy'] = 'no-referrer'
        # The dashboard sets numeric inline style attributes for chart bar sizes only.
        # Keep scripts self-hosted while permitting those data-derived visual widths.
        r.headers['Content-Security-Policy'] = "default-src 'self'; connect-src 'self' https://*.supabase.co; script-src 'self'; style-src 'self'; style-src-attr 'unsafe-inline'; frame-ancestors 'none'"
        if app.config['DASHBOARD_ORIGIN'] and request.headers.get('Origin') == app.config['DASHBOARD_ORIGIN']:
            r.headers['Access-Control-Allow-Origin'] = app.config['DASHBOARD_ORIGIN']
            r.headers['Vary'] = 'Origin'
            r.headers['Access-Control-Allow-Headers'] = 'Authorization, Content-Type'
            r.headers['Access-Control-Allow-Methods'] = 'GET, PUT, OPTIONS'
        return r

    @app.get('/health')
    def health():
        return jsonify(service='FocusSignal', status='ok')

    @app.get('/')
    def dashboard():
        return app.send_static_file('index.html')

    @app.get('/auth-config')
    def auth_config():
        return jsonify(url=app.config['SUPABASE_URL'], key=app.config['SUPABASE_PUBLISHABLE_KEY'])

    def participant_enrollment():
        r = upstream('/rest/v1/rpc/study_participant_enrollment', method='POST', json={'p_owner': g.user_id})
        if r.status_code != 200: raise UpstreamError()
        enrollment = r.json()
        code = enrollment.get('participant_code') if isinstance(enrollment, dict) else None
        if (not isinstance(code, str) or not code.startswith('P-') or len(code) != 34
                or any(char not in '0123456789abcdefABCDEF' for char in code[2:])
                or enrollment.get('experiment_condition') not in ('everyOpen', 'behaviorTriggered')
                or not isinstance(enrollment.get('enrolled_at'), str)):
            raise UpstreamError()
        return enrollment

    @app.route('/api/participant', methods=['GET', 'OPTIONS'])
    def participant():
        if request.method == 'OPTIONS': return '', 204
        return jsonify(participant_enrollment())

    @app.route('/api/sessions/<uuid:session_id>', methods=['PUT','OPTIONS'])
    def save(session_id):
        if request.method == 'OPTIONS': return '',204
        try:
            upload = Upload.model_validate(request.get_json())
            if upload.session.id != session_id: raise ValueError()
        except (ValidationError, ValueError, TypeError):
            return jsonify(error='invalid_session'),400
        enrollment = participant_enrollment()
        # The authenticated account determines identity. Never trust a participant code
        # supplied in the upload; the database RPC independently canonicalizes it too.
        upload.session.participantCode = enrollment['participant_code']
        r = upstream('/rest/v1/rpc/save_study_session', method='POST', json={
            'p_id':str(session_id), 'p_owner':g.user_id, 'p_revision':upload.revision,
            'p_consent_version':upload.consent_version, 'p_consent_at':upload.consent_at.isoformat(),
            'p_data':upload.session.model_dump(mode='json', exclude_none=True),
            'p_observed_at':upload.observed_at.isoformat()})
        if r.status_code != 200: raise UpstreamError()
        result = r.json()
        if result == 'forbidden': return jsonify(error='forbidden'),403
        if result == 'condition_mismatch': return jsonify(error='condition_mismatch'),409
        if result == 'development_only': return jsonify(error='simulated_sessions_are_local_only'),400
        if result == 'conflict': return jsonify(error='revision_conflict'),409
        if result not in ('saved','duplicate'): raise UpstreamError()
        return jsonify(status=result, revision=upload.revision,
                       participant_code=enrollment['participant_code'],
                       experiment_condition=enrollment['experiment_condition'])

    def records(admin=False):
        try:
            limit=int(request.args.get('limit',100)); offset=int(request.args.get('offset',0))
            if not 1 <= limit <= 100 or offset < 0: raise ValueError()
        except ValueError:
            return None, (jsonify(error='invalid_pagination'),400)
        params={'select':'id,revision,session_data,observed_at,participant_code,assignment_type','order':'id.asc','limit':limit,'offset':offset}
        if not admin: params['owner_id']='eq.'+g.user_id
        for arg, field, allowed in [('condition','experimentCondition',{'everyOpen','behaviorTriggered'}),('mode','mode',{'shortcuts','simulated','deviceActivity'})]:
            value=request.args.get(arg)
            if value:
                if value not in allowed: return None,(jsonify(error='invalid_filter'),400)
                params['session_data->>'+field]='eq.'+value
        r=upstream('/rest/v1/study_sessions',params=params)
        if r.status_code != 200: raise UpstreamError()
        rows=r.json()
        if not isinstance(rows,list): raise UpstreamError()
        return rows,None

    @app.route('/api/sessions',methods=['GET','OPTIONS'])
    def own_sessions():
        if request.method == 'OPTIONS': return '',204
        rows,error=records()
        if error: return error
        return jsonify(sessions=rows)

    @app.route('/api/admin/sessions',methods=['GET','OPTIONS'])
    def admin_sessions():
        if request.method == 'OPTIONS': return '',204
        rows,error=records(True)
        if error: return error
        output=[]
        for row in rows:
            s=row['session_data']
            output.append(dict(id=row['id'],participant_code=row.get('participant_code'),
                assignment_type=row.get('assignment_type', 'legacy'), mode=s['mode'],
                condition=s.get('experimentCondition'),status=s['status'],started_at=s['startedAt'],ended_at=s.get('endedAt'),
                **metrics(s,datetime.fromisoformat(row['observed_at'].replace('Z','+00:00')))))
        return jsonify(sessions=output)

    return app
