#!/usr/bin/env python3
"""Bounded load and recovery checks against the real deployed application."""
import argparse,collections,concurrent.futures,datetime,json,statistics,subprocess,threading,time,urllib.request
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('mode',choices=['recover','load']);p.add_argument('--api-url',required=True);p.add_argument('--namespace',default='cleanmarket');p.add_argument('--deployment',default='get-products');p.add_argument('--output',required=True);p.add_argument('--duration',type=int,default=240);p.add_argument('--workers',type=int,default=48);p.add_argument('--cooldown',type=int,default=240);a=p.parse_args()
assert 1<=a.workers<=64 and 30<=a.duration<=360 and 60<=a.cooldown<=360
target=a.api_url.rstrip('/')+'/api/products';started=time.monotonic();stop=threading.Event();lock=threading.Lock()
stats={'ok':0,'failed':0,'latency':collections.deque(maxlen=20000)}
result={'mode':a.mode,'target':target,'start_utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'samples':[]}
def kube(*args):
    r=subprocess.run(['kubectl','-n',a.namespace,*args],text=True,capture_output=True)
    if r.returncode:raise RuntimeError(r.stderr)
    return r.stdout.strip() if args[0]=='delete' else (json.loads(r.stdout) if r.stdout.strip() else {})
def snapshot():
    h=kube('get','hpa',a.deployment+'-hpa','-o','json');d=kube('get','deployment',a.deployment,'-o','json');pods=kube('get','pods','-l','app='+a.deployment,'-o','json')['items']
    ready=[i for i in pods if not i['metadata'].get('deletionTimestamp') and any(c['type']=='Ready' and c['status']=='True' for c in i['status'].get('conditions',[]))]
    with lock:counts={'ok':stats['ok'],'failed':stats['failed']}
    row={'t':round(time.monotonic()-started,2),'utc':datetime.datetime.now(datetime.timezone.utc).isoformat(),'hpa':h.get('status',{}),'desired':d['spec']['replicas'],'available':d.get('status',{}).get('availableReplicas',0),'ready_uids':[i['metadata']['uid'] for i in ready],'pods':[{'name':i['metadata']['name'],'uid':i['metadata']['uid'],'node':i['spec'].get('nodeName')} for i in ready],**counts}
    result['samples'].append(row);print(json.dumps({k:row[k] for k in ['t','desired','available','ok','failed']}),flush=True)
    return row
def worker(interval=0):
    while not stop.is_set():
        t=time.monotonic();ok=False
        try:
            with urllib.request.urlopen(target,timeout=12) as r:ok=r.status==200 and isinstance(json.loads(r.read()),list)
        except Exception:pass
        with lock:stats['ok' if ok else 'failed']+=1;stats['latency'].append(time.monotonic()-t)
        if interval:stop.wait(interval)
try:
    baseline=snapshot();assert baseline['available']>=2,'Se requieren dos réplicas disponibles'
    if a.mode=='recover':
        thread=threading.Thread(target=worker,args=(.25,),daemon=True);thread.start();time.sleep(3)
        victim=baseline['pods'][0];result['deleted_pod']=victim;result['delete_t']=round(time.monotonic()-started,2)
        kube('delete','pod',victim['name'],'--wait=false','-o','name')
        deadline=time.monotonic()+120
        while time.monotonic()<deadline:
            row=snapshot()
            new=set(row['ready_uids'])-set(baseline['ready_uids'])
            if victim['uid'] not in row['ready_uids'] and new and row['available']>=baseline['desired']:
                result['replacement_uids']=list(new);result['recovery_seconds']=round(row['t']-result['delete_t'],2);break
            time.sleep(2)
        else:raise AssertionError('No se acreditó reemplazo y recuperación en 120 segundos')
        time.sleep(5);snapshot();stop.set();thread.join(15)
        assert stats['ok']>0
        result['success']=True;result['http_errors_observed']=stats['failed']
    else:
        pool=concurrent.futures.ThreadPoolExecutor(max_workers=a.workers);futures=[pool.submit(worker) for _ in range(a.workers)]
        scaled=False;deadline=time.monotonic()+a.duration
        while time.monotonic()<deadline:
            time.sleep(15);row=snapshot()
            total=row['ok']+row['failed']
            if total>100 and row['failed']/total>.25:raise AssertionError('Carga detenida: más de 25% de solicitudes fallidas')
            if row['desired']>baseline['desired'] and row['available']>baseline['available']:
                if scaled:break
                scaled=True
        stop.set();pool.shutdown(wait=True)
        result['scale_out_observed']=scaled
        assert scaled,'No se observó aumento de réplicas disponibles bajo la carga aplicada'
        result['load_stopped_t']=round(time.monotonic()-started,2)
        deadline=time.monotonic()+a.cooldown
        while time.monotonic()<deadline:
            time.sleep(15);row=snapshot()
            if row['desired']==baseline['desired'] and row['available']==baseline['available']:break
        else:raise AssertionError('El retorno al número inicial de réplicas no se observó en el plazo')
        result['scale_down_observed']=True;result['success']=True
finally:
    stop.set()
    result['elapsed_seconds']=round(time.monotonic()-started,2)
    with lock:result['requests']={k:stats[k] for k in ['ok','failed']};lat=list(stats['latency'])
    if lat:result['latency_ms']={'mean':round(statistics.mean(lat)*1000,2),'p95':round(sorted(lat)[int(.95*(len(lat)-1))]*1000,2)}
    out=Path(a.output);out.parent.mkdir(parents=True,exist_ok=True);out.write_text(json.dumps(result,indent=2,ensure_ascii=False))
