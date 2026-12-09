#!/usr/bin/env python3
"""Functional test against a deployed API. Creates temporary test products/orders."""
import argparse,json,time,uuid,urllib.request,urllib.error
p=argparse.ArgumentParser();p.add_argument('api_url');p.add_argument('--output',default='e2e-result.json');a=p.parse_args()
base=a.api_url.rstrip('/');uid='et-test-'+uuid.uuid4().hex[:12]
evidence={'userId':uid,'checks':[],'api':base}
def call(route,method='GET',body=None,expected=200):
    data=None if body is None else json.dumps(body).encode()
    req=urllib.request.Request(base+route,data=data,method=method,headers={'Content-Type':'application/json'})
    try:
        with urllib.request.urlopen(req,timeout=30) as r:status=r.status;headers=dict(r.headers);raw=r.read()
    except urllib.error.HTTPError as r:status=r.code;headers=dict(r.headers);raw=r.read()
    result=json.loads(raw) if raw else {}
    assert status==expected,(method,route,status,result)
    evidence['checks'].append({'method':method,'route':route,'status':status})
    return result
try:
    products=call('/api/products');assert isinstance(products,list)
    first=call('/api/products','POST',{'nombre':'Prueba ET '+uid,'descripcion':'Temporal','precio':2490,'stock':10,'categoria':'Validacion'},201)
    pid=str(first['id'])
    call('/api/products/'+pid,'PUT',{'nombre':first['nombre'],'descripcion':'Actualizado','precio':2990,'stock':8,'categoria':'Validacion'})
    assert float(call('/api/products/'+pid)['precio'])==2990
    second=call('/api/products','POST',{'nombre':'Segundo '+uid,'precio':990,'stock':5,'categoria':'Validacion'},201)
    for product,quantity,price in [(first,2,2990),(second,1,990)]:
        call('/api/cart','POST',{'userId':uid,'productId':str(product['id']),'nombre':product['nombre'],'precio':price,'cantidad':quantity})
    cart=call('/api/cart?userId='+uid);assert cart['total']==6970 and len(cart['items'])==2
    assert not call('/api/cart?userId='+uid+'-other')['items']
    call('/api/cart/'+str(second['id'])+'?userId='+uid,'DELETE')
    cart=call('/api/cart?userId='+uid);assert cart['total']==5980 and len(cart['items'])==1
    order=call('/api/orders','POST',{'userId':uid},202);assert order['estado']=='pendiente' and order['total']==5980
    evidence['orderId']=order['orderId'];evidence['cartSnapshot']=cart['items'];evidence['orderTotal']=order['total']
    for attempt in range(60):
        status=call('/api/orders/'+order['orderId']+'?userId='+uid)
        if status['estado']=='procesado':break
        time.sleep(2)
    assert status['estado']=='procesado',status
    assert not call('/api/cart?userId='+uid)['items']
    call('/api/orders/'+order['orderId']+'?userId='+uid+'-other',expected=404)
    for id in [pid,str(second['id'])]:call('/api/products/'+id,'DELETE')
    evidence['success']=True
finally:
    with open(a.output,'w') as f:json.dump(evidence,f,indent=2,ensure_ascii=False)
print(json.dumps({'success':True,'orderId':evidence['orderId'],'checks':len(evidence['checks'])}))
