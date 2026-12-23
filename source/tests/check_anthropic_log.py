import json
reqs=json.load(open(r'work\mock_llm_requests.json',encoding='utf-8'))
anth=[r for r in reqs if r['path'].endswith('/messages')]
print('total',len(reqs),'anthropic',len(anth),'paths',[r['path'] for r in anth])
valid=[r for r in anth if r['path']=='/anthvalid/v1/messages' and len(r['body']['messages'])==1 and r['body']['messages'][0]['content'].startswith('请只回复')==False]
r=valid[0]; h=r['headers']; b=r['body']; ms=b['messages']
checks={
 'x-api-key':h.get('x-api-key')=='sk-ant-test-123',
 'anthropic-version':h.get('anthropic-version')=='2023-06-01',
 'bearer':h.get('authorization')=='Bearer sk-ant-test-123',
 'no-origin':'origin' not in h,
 'max_tokens':b.get('max_tokens')==777,
 'system_top':'system' in b and '游戏概述' in b['system'] and 'ANTH_EXTRA_MARKER' in b['system'],
 'system_not_in_messages':all(m['role']!='system' for m in ms),
 'user_has_legal':any('legal_actions' in m['content'] for m in ms),
}
print(checks); print('all',all(checks.values()))
retry=[r for r in anth if r['path']=='/anthretry/v1/messages']; print('retry calls',len(retry),'second roles',[m['role'] for m in retry[1]['body']['messages']], 'repair_text', any('上一次的输出无效' in m['content'] for m in retry[1]['body']['messages']))
una=[r for r in anth if r['path']=='/anthunauth/v1/messages']; print('unauth',len(una), 'body', una[0]['body'].get('model'), 'key', una[0]['headers'].get('x-api-key'))
