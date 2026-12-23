import json,os
p=r'work\mock_llm_requests.json'
reqs=json.load(open(p,encoding='utf-8'))
print('total requests',len(reqs))
from collections import Counter
print('paths',Counter(r['path'] for r in reqs))
print('methods',Counter(r['method'] for r in reqs))
print('any Origin header',any('origin' in r['headers'] for r in reqs))
print('valid decision requests',sum(1 for r in reqs if r['path'].startswith('/valid/') and not any('连接测试助手' in str(m.get('content','')) for m in r['body'].get('messages',[]))))
decision=[r for r in reqs if r['path'].startswith('/valid/') and not any('连接测试助手' in str(m.get('content','')) for m in r['body'].get('messages',[]))]
ok=True
for i,r in enumerate(decision):
    body=r['body']; sysmsg=body['messages'][0]['content']; usermsg=body['messages'][1]['content']
    checks={
      'rules': all(x in sysmsg for x in ['【游戏概述】','【弹匣与信息】','【道具规则】','handsaw（手锯）','adrenaline（肾上腺素）','legal_actions']),
      'extra': 'EXTRA_MARKER_测试' in sysmsg,
      'state_json': 'legal_actions' in usermsg and 'private_knowledge' in usermsg,
      'auth': r['headers'].get('authorization')=='Bearer test-secret-key',
      'no_origin': 'origin' not in r['headers'],
    }
    if not all(checks.values()): ok=False; print('bad request',i,checks,r['path'])
print('valid decision requests all checks',ok)
all_views=[]
for r in reqs:
    for m in r.get('body',{}).get('messages',[]):
        c=str(m.get('content',''))
        if 'legal_actions' in c and c.find('{')!=-1:
            try:
                obj,_=json.JSONDecoder().raw_decode(c[c.find('{'):])
                all_views.append(obj)
            except: pass
print('views captured',len(all_views))
print('view top keys',sorted(set(k for v in all_views for k in v.keys())))
# ensure no view includes a raw shell order key or private knowledge of others
print('forbidden keys found', [v for v in all_views if any(k in v for k in ['shells_order','actual_shells'])][:1])
print('self system prompt sample begins', decision[0]['body']['messages'][0]['content'][:140] if decision else None)
print('retry paths count',sum(1 for r in reqs if r['path'].startswith('/retry/')))
