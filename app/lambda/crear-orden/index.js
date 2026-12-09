const { randomUUID } = require('node:crypto');
const { DynamoDBClient } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, QueryCommand, GetCommand, PutCommand, DeleteCommand } = require('@aws-sdk/lib-dynamodb');
const { SQSClient, SendMessageCommand } = require('@aws-sdk/client-sqs');
const db = DynamoDBDocumentClient.from(new DynamoDBClient({}));
const sqs = new SQSClient({});
const TableName = process.env.TABLE_NAME || 'carrito-cleanmarket';
const headers = {'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'Content-Type','Access-Control-Allow-Methods':'GET,POST,OPTIONS','Content-Type':'application/json'};
const reply = (statusCode,data) => ({statusCode,headers,body:JSON.stringify(data)});
exports.handler = async event => {
  if (event.httpMethod === 'OPTIONS') return reply(200,{});
  let body;
  try { body=event.body ? JSON.parse(event.body) : {}; } catch { return reply(400,{error:'JSON inválido'}); }
  const userId = event.httpMethod === 'GET' ? event.queryStringParameters?.userId : body.userId;
  if (typeof userId !== 'string' || !/^[\w-]{1,100}$/.test(userId)) return reply(400,{error:'userId inválido'});
  try {
    if (event.httpMethod === 'GET') {
      const orderId=event.pathParameters?.orderId;
      if (typeof orderId !== 'string' || !/^ORD-[\w-]{1,60}$/.test(orderId)) return reply(400,{error:'orderId inválido'});
      const {Item} = await db.send(new GetCommand({TableName,Key:{userId,productId:'ORDER#'+orderId},ConsistentRead:true}));
      if (!Item || Item.expiresAt<=Date.now()/1000) return reply(404,{error:'Orden no encontrada'});
      return reply(200,{orderId:Item.orderId,estado:Item.estado,total:Item.total,processedAt:Item.processedAt});
    }
    if (event.httpMethod !== 'POST') return reply(405,{error:'Método no permitido'});
    let items=[],key;
    do {
      const r=await db.send(new QueryCommand({TableName,KeyConditionExpression:'userId = :u AND begins_with(productId, :p)',ExpressionAttributeValues:{':u':userId,':p':'PRODUCT#'},ConsistentRead:true,ExclusiveStartKey:key}));
      items.push(...(r.Items||[])); key=r.LastEvaluatedKey;
    } while(key);
    items=items.filter(i=>i.expiresAt>Date.now()/1000);
    if(!items.length) return reply(400,{error:'El carrito está vacío'});
    const total=Math.round(items.reduce((s,i)=>s+Number(i.precio)*i.cantidad,0)*100)/100;
    if(!Number.isFinite(total)||total<=0) return reply(400,{error:'Total inválido'});
    const order={orderId:'ORD-'+randomUUID(),userId,items,total};
    const Item={userId,productId:'ORDER#'+order.orderId,orderId:order.orderId,total,estado:'pendiente',expiresAt:Math.floor(Date.now()/1000)+30*86400};
    await db.send(new PutCommand({TableName,Item}));
    try { await sqs.send(new SendMessageCommand({QueueUrl:process.env.QUEUE_URL,MessageBody:JSON.stringify(order)})); }
    catch(error) {
      // A network error can be ambiguous: SQS may have accepted the message.
      // Keep the identifier available for reconciliation; never claim processing.
      console.error(error);
      return reply(503,{error:'No se pudo confirmar el envío. Consulte el estado antes de repetir.',orderId:order.orderId,estado:'pendiente'});
    }
    return reply(202,{orderId:order.orderId,total,estado:'pendiente',message:'Pedido recibido; procesamiento pendiente'});
  } catch(error) { console.error(error); return reply(500,{error:'No se pudo crear o consultar la orden'}); }
};
