import unittest
from unittest.mock import patch, Mock
from datetime import datetime
from pydantic import ValidationError
from app import create_app
from schema import metrics
U='11111111-1111-4111-8111-111111111111';S='22222222-2222-4222-8222-222222222222';T='33333333-3333-4333-8333-333333333333';D='44444444-4444-4444-8444-444444444444'
CODE='P-'+'a'*32
CONDITION='everyOpen'
ENROLLMENT={'participant_code':CODE,'experiment_condition':CONDITION,'enrolled_at':'2026-12-01T12:00:00+00:00'}
def reply(data,status=200): return Mock(status_code=status,json=lambda:data)
def sample():
 return dict(revision=1,consent_version='study-v1',consent_at='2026-11-27T12:00:00Z',observed_at='2026-11-27T12:02:00Z',session=dict(id=S,mode='shortcuts',experimentCondition=CONDITION,startedAt='2026-11-27T12:00:00Z',scheduledEnd='2026-11-27T12:30:00Z',status='active',triggers=[dict(id=T,timestamp='2026-11-27T12:01:00Z',kind='repeatedAttempts',reportedIntent='unsure')],decisions=[dict(id=D,triggerID=T,timestamp='2026-11-27T12:01:01Z',decision='goBack',reopenObservationEndsAt='2026-11-27T12:04:01Z')]))
class APITests(unittest.TestCase):
 def setUp(self):
  self.c=create_app(dict(TESTING=True,SUPABASE_URL='https://example.supabase.co',SUPABASE_SERVER_KEY='server',ADMIN_USER_IDS=U)).test_client();self.h={'Authorization':'Bearer participant'}
 def test_health(self): self.assertEqual(self.c.get('/health').json,dict(service='FocusSignal',status='ok'))
 def test_dashboard_shell_and_built_assets(self):
  r=self.c.get('/'); self.assertEqual(r.status_code,200); self.assertIn(b'FocusSignal',r.data)
  import re
  scripts=re.findall(rb'src="([^"]+\.js)"',r.data); self.assertTrue(scripts)
  styles=re.findall(rb'href="([^"]+\.css)"',r.data); self.assertTrue(styles)
  asset=self.c.get(scripts[0].decode()); style=self.c.get(styles[0].decode())
  self.assertEqual(asset.status_code,200); self.assertEqual(style.status_code,200)
  self.assertIn("style-src-attr 'unsafe-inline'",r.headers['Content-Security-Policy'])
  self.assertIn("script-src 'self'",r.headers['Content-Security-Policy'])
  asset.close(); style.close(); r.close()
 @patch('app.requests.request')
 def test_missing_auth(self,m):
  self.assertEqual(self.c.get('/api/sessions').status_code,401);m.assert_not_called()
 @patch('app.requests.request')
 def test_invalid_auth(self,m):
  m.return_value=reply({},401);self.assertEqual(self.c.get('/api/sessions',headers=self.h).status_code,401)
 @patch('app.requests.request')
 def test_owner_filter(self,m):
  m.side_effect=[reply({'id':U}),reply([])];self.assertEqual(self.c.get('/api/sessions',headers=self.h).status_code,200);self.assertEqual(m.call_args.kwargs['params']['owner_id'],'eq.'+U)
 @patch('app.requests.request')
 def test_admin_denied(self,m):
  m.return_value=reply({'id':S});self.assertEqual(self.c.get('/api/admin/sessions',headers=self.h).status_code,403)
 @patch('app.requests.request')
 def test_verified_owner(self,m):
  m.side_effect=[reply({'id':U}),reply(ENROLLMENT),reply('saved')]
  response=self.c.put('/api/sessions/'+S,headers=self.h,json=sample())
  self.assertEqual(response.status_code,200);self.assertEqual(response.json['experiment_condition'],CONDITION)
  self.assertEqual(m.call_args.kwargs['json']['p_owner'],U)
 @patch('app.requests.request')
 def test_private_fields_and_duplicate_ids(self,m):
  for change in ('private','duplicate'):
   m.return_value=reply({'id':U});data=sample()
   if change=='private':data['session']['triggers'][0]['returnURL']='secret'
   else:data['session']['triggers']*=2
   self.assertEqual(self.c.put('/api/sessions/'+S,headers=self.h,json=data).status_code,400)
 @patch('app.requests.request')
 def test_atomic_results(self,m):
  for result,status in [('forbidden',403),('conflict',409),('duplicate',200)]:
   m.side_effect=[reply({'id':U}),reply(ENROLLMENT),reply(result)];self.assertEqual(self.c.put('/api/sessions/'+S,headers=self.h,json=sample()).status_code,status)
 @patch('app.requests.request')
 def test_condition_mismatch_is_conflict(self,m):
  data=sample();data['session']['experimentCondition']='behaviorTriggered'
  m.side_effect=[reply({'id':U}),reply(ENROLLMENT),reply('condition_mismatch')]
  response=self.c.put('/api/sessions/'+S,headers=self.h,json=data)
  self.assertEqual(response.status_code,409);self.assertEqual(response.json['error'],'condition_mismatch')
 @patch('app.requests.request')
 def test_failure_no_leak(self,m):
  m.return_value=reply({'secret':'hidden'},500);self.assertEqual(self.c.get('/api/sessions',headers=self.h).json,{'error':'upstream_unavailable'})
 def test_incomplete_window(self):
  r=metrics(sample()['session'],datetime.fromisoformat('2026-11-27T12:02:00+00:00'));self.assertEqual(r['incomplete_followup'],1);self.assertIsNone(r['reopen_rate']);self.assertIsNone(r['intentional_interruption_rate']);self.assertIsNone(r['usefulness'])
 def test_complete_window(self):
  r=metrics(sample()['session'],datetime.fromisoformat('2026-11-27T12:05:00+00:00'));self.assertEqual(r['no_reopen_observed'],1);self.assertEqual(r['reopen_rate'],0)
 def test_ended_cuts_observation(self):
  s=sample()['session'];s.update(status='completed',endedAt='2026-11-27T12:02:00Z');self.assertEqual(metrics(s,datetime.fromisoformat('2026-11-27T12:10:00+00:00'))['incomplete_followup'],1)
 def test_feedback_and_early_end_metrics(self):
  s=sample()['session'];s.update(status='completed',endedAt='2026-11-27T12:02:00Z',endReason='neededBreak',ratings={'usefulness':4,'annoyance':2,'returnedToTask':'partly'})
  r=metrics(s,datetime.fromisoformat('2026-11-27T12:10:00+00:00'))
  self.assertTrue(r['ended_early']);self.assertEqual(r['end_reason'],'neededBreak');self.assertEqual(r['returned_to_task'],'partly')
 def test_optional_feedback_does_not_break_older_uploads(self):
  s=sample()['session'];r=metrics(s,datetime.fromisoformat('2026-11-27T12:02:00+00:00'))
  self.assertFalse(r['ended_early']);self.assertIsNone(r['end_reason']);self.assertIsNone(r['returned_to_task'])
 def test_legacy_opening_measurements_remain_unknown(self):
  r=metrics(sample()['session'],datetime.fromisoformat('2026-11-27T12:02:00+00:00'))
  self.assertIsNone(r['reported_app_openings']);self.assertIsNone(r['intervention_openings'])
  self.assertIsNone(r['below_threshold_openings']);self.assertIsNone(r['suppressed_openings'])
  self.assertIsNone(r['interventions_per_opening']);self.assertIsNone(r['interventions_per_hour'])
 def test_opening_metrics_validate_and_use_completed_session_time(self):
  s=sample()['session'];s.update(status='completed',endedAt='2026-11-27T12:02:00Z',
    reportedAppOpenings=5,interventionOpenings=1,belowThresholdOpenings=2,suppressedOpenings=2)
  r=metrics(s,datetime.fromisoformat('2026-11-27T12:05:00+00:00'))
  self.assertEqual(r['reported_app_openings'],5);self.assertEqual(r['intervention_openings'],1)
  self.assertEqual(r['below_threshold_openings'],2);self.assertEqual(r['suppressed_openings'],2)
  self.assertEqual(r['interventions_per_opening'],0.2);self.assertEqual(r['interventions_per_hour'],30)
 def test_invalid_or_partial_opening_counters_are_rejected(self):
  for changes in (
   {'reportedAppOpenings':5,'interventionOpenings':1,'belowThresholdOpenings':2,'suppressedOpenings':1},
   {'reportedAppOpenings':5,'interventionOpenings':1,'belowThresholdOpenings':2},
   {'reportedAppOpenings':5,'interventionOpenings':0,'belowThresholdOpenings':3,'suppressedOpenings':2},
  ):
   data=sample()['session'];data.update(changes)
   with self.assertRaises(ValidationError): metrics(data,datetime.fromisoformat('2026-11-27T12:05:00+00:00'))
 def test_opening_counters_are_not_added_again_on_upload_retry(self):
  # The API forwards a stable session snapshot; database revision/idempotency, not additive
  # event writes, preserves the same counters on a retry.
  from unittest.mock import patch
  with patch('app.requests.request') as upstream:
   data=sample();data['session'].update(reportedAppOpenings=1,interventionOpenings=1,
                                      belowThresholdOpenings=0,suppressedOpenings=0)
   upstream.side_effect=[reply({'id':U}),reply(ENROLLMENT),reply('saved'),
                         reply({'id':U}),reply(ENROLLMENT),reply('duplicate')]
   first=self.c.put('/api/sessions/'+S,headers=self.h,json=data)
   second=self.c.put('/api/sessions/'+S,headers=self.h,json=data)
   self.assertEqual(first.status_code,200);self.assertEqual(second.status_code,200)
   self.assertEqual(second.json['status'],'duplicate')
   saved_payloads=[call.kwargs['json']['p_data'] for call in upstream.call_args_list if call.kwargs.get('json',{}).get('p_data')]
   self.assertEqual(saved_payloads[0],saved_payloads[1])
   self.assertEqual(saved_payloads[1]['reportedAppOpenings'],1)
 @patch('app.requests.request')
 def test_admin_results_expose_feedback_and_early_end(self,m):
  s=sample()['session'];s.update(status='completed',endedAt='2026-11-27T12:02:00Z',endReason='neededBreak',ratings={'usefulness':4,'annoyance':2,'returnedToTask':'partly'})
  m.side_effect=[reply({'id':U}),reply([dict(id=S,revision=2,session_data=s,observed_at='2026-11-27T12:10:00Z',participant_code=CODE,assignment_type='enrollment')])]
  r=self.c.get('/api/admin/sessions',headers=self.h)
  self.assertEqual(r.status_code,200);row=r.json['sessions'][0]
  self.assertTrue(row['ended_early']);self.assertEqual(row['end_reason'],'neededBreak');self.assertEqual(row['returned_to_task'],'partly')
  self.assertEqual(row['participant_code'],CODE);self.assertEqual(row['assignment_type'],'enrollment')

 @patch('app.requests.request')
 def test_participant_profile_uses_verified_owner(self,m):
  m.side_effect=[reply({'id':U}),reply(ENROLLMENT)]
  r=self.c.get('/api/participant?owner_id='+S,headers=self.h)
  self.assertEqual(r.json,ENROLLMENT)
  self.assertEqual(m.call_args.kwargs['json'],{'p_owner':U})
 @patch('app.requests.request')
 def test_invalid_enrollment_response_fails_closed(self,m):
  invalid=dict(ENROLLMENT,experiment_condition='clientSelected')
  m.side_effect=[reply({'id':U}),reply(invalid)]
  self.assertEqual(self.c.get('/api/participant',headers=self.h).status_code,503)
 @patch('app.requests.request')
 def test_participant_requires_auth(self,m):
  self.assertEqual(self.c.get('/api/participant').status_code,401);m.assert_not_called()
 @patch('app.requests.request')
 def test_client_code_is_never_authoritative(self,m):
  for supplied in (None,'P01','another-account-code'):
   data=sample();data['session']['participantCode']=supplied
   m.side_effect=[reply({'id':U}),reply(ENROLLMENT),reply('saved')]
   r=self.c.put('/api/sessions/'+S,headers=self.h,json=data)
   self.assertEqual(r.status_code,200)
   self.assertEqual(r.json['participant_code'],CODE)
   self.assertEqual(r.json['experiment_condition'],CONDITION)
   self.assertEqual(m.call_args.kwargs['json']['p_data']['participantCode'],CODE)
 @patch('app.requests.request')
 def test_missing_participant_migration_fails_closed(self,m):
  m.side_effect=[reply({'id':U}),reply({'error':'missing rpc'},404)]
  self.assertEqual(self.c.put('/api/sessions/'+S,headers=self.h,json=sample()).status_code,503)
  self.assertEqual(m.call_count,2)
