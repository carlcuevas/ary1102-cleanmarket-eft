#!/usr/bin/env python3
"""Replay the same order through SQS; correlate messageId with logs and one RDS row."""
import argparse,json,os,subprocess,time,urllib.request,uuid
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--api-url',required=True);p.add_argument('--queue-url',required=True);p.add_argument('--processor-function',required=True);p.add_argument('--order-id');p.add_argument('--event-file');p.add_argument('--namespace',default='cleanmarket');p.add_argument('--profile',default=os.environ.get('AWS_PROFILE',''));p.add_argument('--region',default='us-east-1');p.add_argument('--output',required=True);a=p.parse_args()
started=time.monotonic();out=Path(a.output);out.parent.mkdir(parents=True,exist_ok=True)
def aws(service,op,**kw):
    cmd=['aws',*(['--profile',a.profile] if a.profile else []),'--region',a.region,service,op,'--output','json']
    if kw:cmd+=['--cli-input-json',json.dumps(kw)]
    r=subprocess.run(cmd,capture_output=True,text=True)
    if r.returncode:raise RuntimeError(op+': '+r.stderr)
    return json.loads(r.stdout)
def api(route,method='GET',body=None):
    r=urllib.request.Request(a.api_url.rstrip('/')+route,method=method,data=json.dumps(body).encode() if body is not None else None,headers={'Content-Type':'application/json'})
    with urllib.request.urlopen(r,timeout=20) as response:return json.load(response)
def rows(order_id):
    script="(async()=>{const c=await require('mysql2/promise').createConnection({host:process.env.DB_HOST,user:process.env.DB_USER,password:process.env.DB_PASS,database:process.env.DB_NAME});const [r]=await c.execute('SELECT order_id,total,estado,items FROM ordenes WHERE order_id=?',[ORDER]);console.log(JSON.stringify(r));await c.end()})().catch(e=>{console.error(e.message);process.exit(1)})".replace('ORDER',json.dumps(order_id))
    r=subprocess.run(['kubectl','-n',a.namespace,'exec','deployment/get-products','--','node','-e',script],capture_output=True,text=True,check=True);return json.loads(r.stdout)
if a.event_file:
    order=json.loads(Path(a.event_file).read_text());order_id=order['orderId']
elif a.order_id:
    found=rows(a.order_id);assert len(found)==1
    # A replay must retain the original payload, including item versions.
    raise SystemExit('Para reutilizar un orderId, indique --event-file con el evento original guardado')
else:
    uid='idempotency-'+uuid.uuid4().hex[:12];product=api('/api/products')[0]
    api('/api/cart','POST',{'userId':uid,'productId':str(product['id']),'nombre':product['nombre'],'precio':float(product['precio']),'cantidad':1})
    cart=api('/api/cart?userId='+uid);received=api('/api/orders','POST',{'userId':uid});order_id=received['orderId']
    order={'orderId':order_id,'userId':uid,'total':cart['total'],'items':[{**i,'productId':'PRODUCT#'+i['productId']} for i in cart['items']]}
    for attempt in range(45):
        if api('/api/orders/'+order_id+'?userId='+uid)['estado']=='procesado':break
        time.sleep(2)
    else:raise AssertionError('La orden original no fue procesada')
event=out.with_suffix('.event.json');event.write_text(json.dumps(order,indent=2,ensure_ascii=False))
before=rows(order_id);assert len(before)==1 and before[0]['estado']=='procesado'
sent=aws('sqs','send-message',QueueUrl=a.queue_url,MessageBody=json.dumps(order));message_id=sent['MessageId']
print('Reenvío SQS:',message_id,'orderId:',order_id,flush=True)
for attempt in range(30):
    logs=aws('logs','filter-log-events',logGroupName='/aws/lambda/'+a.processor_function,filterPattern='"'+message_id+'"').get('events',[])
    if logs:break
    time.sleep(2)
else:raise AssertionError('No se acreditó el procesamiento del mensaje repetido en CloudWatch')
after=rows(order_id);assert len(after)==1 and after[0]['total']==before[0]['total'] and after[0]['estado']=='procesado'
result={'success':True,'orderId':order_id,'messageId':message_id,'rows_before':len(before),'rows_after':len(after),'total':after[0]['total'],'processor_log_matches':len(logs),'event_file':event.name,'elapsed_seconds':round(time.monotonic()-started,2)}
out.write_text(json.dumps(result,indent=2));print(json.dumps(result),flush=True)
