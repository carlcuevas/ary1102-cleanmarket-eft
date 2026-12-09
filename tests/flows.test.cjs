const {test}=require('node:test');
const assert=require('node:assert/strict');
const vm=require('node:vm');
const fs=require('node:fs');
const path=require('node:path');

function handler(name,store={items:new Map(),orders:new Map(),messages:[],rows:new Map(),calls:[],failSQL:false}) {
  const commands={};
  for(const n of ['QueryCommand','PutCommand','GetCommand','UpdateCommand','DeleteCommand','SendMessageCommand'])commands[n]=class {constructor(input){this.input=input;this.kind=n;}};
  const send=async c=>{
    const q=c.input;store.calls.push(c.kind);
    if(c.kind==='QueryCommand')return {Items:[...store.items.values()].filter(i=>i.userId===q.ExpressionAttributeValues[':u']&&i.productId.startsWith(q.ExpressionAttributeValues[':p']))};
    const key=o=>o.userId+':'+o.productId;
    if(c.kind==='PutCommand'){(q.Item.productId.startsWith('ORDER#')?store.orders:store.items).set(key(q.Item),q.Item);return {};}
    if(c.kind==='GetCommand')return {Item:store.orders.get(key(q.Key))};
    if(c.kind==='UpdateCommand'){assert(store.rows.size>0,'no success before RDS commit');Object.assign(store.orders.get(key(q.Key)),{estado:'procesado',processedAt:q.ExpressionAttributeValues[':t']});return {};}
    if(c.kind==='DeleteCommand'){
      if(q.ConditionExpression && store.items.get(key(q.Key))?.version!==q.ExpressionAttributeValues[':v'])throw Object.assign(new Error('changed'),{name:'ConditionalCheckFailedException'});
      store.items.delete(key(q.Key));return {};
    }
    if(c.kind==='SendMessageCommand'){store.messages.push(JSON.parse(q.MessageBody));return {};}
    throw new Error(c.kind);
  };
  const fakeRequire=n=>{
    if(n==='node:crypto')return require(n);
    if(n==='mysql2/promise')return {createConnection:async()=>({execute:async(sql,values)=>{if(store.failSQL)throw new Error('RDS unavailable');assert(sql.includes('ON DUPLICATE KEY'));store.rows.set(values[0],values);},end:async()=>{store.closed=true;}})};
    if(n==='@aws-sdk/client-dynamodb')return {DynamoDBClient:class{}};
    if(n==='@aws-sdk/client-sqs')return {SQSClient:class{async send(c){return send(c);}},...commands};
    if(n==='@aws-sdk/lib-dynamodb')return {DynamoDBDocumentClient:{from:()=>({send})},...commands};
    throw new Error(n);
  };
  const context={exports:{},require:fakeRequire,process:{env:{TABLE_NAME:'test',QUEUE_URL:'test'}},console,Date};
  vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../app/lambda',name,'index.js'),'utf8'),context);
  return {run:context.exports.handler,store};
}
const event=(method,body,query={},params={})=>({httpMethod:method,body:body===undefined?null:JSON.stringify(body),queryStringParameters:query,pathParameters:params});
test('cart -> pending order -> RDS -> confirmed status; redelivery does not duplicate',async()=>{
  const cart=handler('procesar-carrito'), s=cart.store;
  assert.equal((await cart.run(event('POST',{userId:'user1',productId:'1',nombre:'Jabón',precio:2490,cantidad:2}))).statusCode,200);
  const creator=handler('crear-orden',s);
  const response=await creator.run(event('POST',{userId:'user1'}));
  assert.equal(response.statusCode,202);
  const order=JSON.parse(response.body);assert.equal(order.total,4980);assert.equal(order.estado,'pendiente');
  const get=()=>creator.run(event('GET',undefined,{userId:'user1'},{orderId:order.orderId}));
  assert.equal(JSON.parse((await get()).body).estado,'pendiente');
  assert.equal((await creator.run(event('GET',undefined,{userId:'other'},{orderId:order.orderId}))).statusCode,404);
  const processor=handler('procesar-orden',s), batch={Records:[{body:JSON.stringify(s.messages[0])}]};
  await processor.run(batch);await processor.run(batch);
  assert.equal(s.rows.size,1);assert.equal(s.items.size,0);assert.equal(JSON.parse((await get()).body).estado,'procesado');assert(s.closed);
});
test('RDS failure is retriable and never marks order processed',async()=>{
  const cart=handler('procesar-carrito'),s=cart.store;
  await cart.run(event('POST',{userId:'user1',productId:'1',nombre:'Jabón',precio:10,cantidad:1}));
  await handler('crear-orden',s).run(event('POST',{userId:'user1'}));
  s.failSQL=true;
  await assert.rejects(handler('procesar-orden',s).run({Records:[{body:JSON.stringify(s.messages[0])}]}),/RDS unavailable/);
  assert.equal([...s.orders.values()][0].estado,'pendiente');assert.equal(s.items.size,1);assert(s.closed);
});
test('expiration, input validation and concurrent cart change',async()=>{
  const cart=handler('procesar-carrito'),s=cart.store;
  assert.equal((await cart.run({httpMethod:'POST',body:'bad'})).statusCode,400);
  assert.equal((await cart.run(event('POST',{userId:'u',productId:'1',nombre:'x',precio:-1,cantidad:1}))).statusCode,400);
  await cart.run(event('POST',{userId:'u',productId:'1',nombre:'x',precio:10,cantidad:1}));
  [...s.items.values()][0].expiresAt=1;
  assert.equal(JSON.parse((await cart.run(event('GET',undefined,{userId:'u'}))).body).items.length,0);
  assert.equal((await handler('crear-orden',s).run(event('POST',{userId:'u'}))).statusCode,400);
  await cart.run(event('POST',{userId:'u',productId:'1',nombre:'x',precio:10,cantidad:1}));
  await handler('crear-orden',s).run(event('POST',{userId:'u'}));
  await cart.run(event('POST',{userId:'u',productId:'1',nombre:'x',precio:10,cantidad:2}));
  await handler('procesar-orden',s).run({Records:[{body:JSON.stringify(s.messages[0])}]});
  assert.equal([...s.items.values()][0].cantidad,2,'newer cart must not be deleted');
});
test('frontend uses configured API Gateway base for products, cart and orders',async()=>{
  const urls=[];
  const c={window:{CLEANMARKET_CONFIG:{apiBase:'https://example.execute-api.us-east-1.amazonaws.com/prod/',serverlessEnabled:true}},localStorage:{getItem:()=> 'user1'},document:{addEventListener(){}},console,fetch:async url=>{urls.push(url);return {ok:true,text:async()=>JSON.stringify({})};}};
  vm.createContext(c);vm.runInContext(fs.readFileSync(path.join(__dirname,'../app/frontend/js/app.js'),'utf8'),c);
  await vm.runInContext("Promise.all(['/api/products','/api/cart','/api/orders/ORD-x'].map(p=>request(p)))",c);
  assert(urls.every(u=>u.startsWith('https://example.execute-api.us-east-1.amazonaws.com/prod/api/')));
  assert(urls.every(u=>!/:300[1-4]/.test(u)));
});
