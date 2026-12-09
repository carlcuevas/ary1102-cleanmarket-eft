// Adaptación docente v2. userId identifica una sesión, no autentica al usuario.
const { DynamoDBClient } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, QueryCommand, PutCommand, DeleteCommand } = require('@aws-sdk/lib-dynamodb');
const db = DynamoDBDocumentClient.from(new DynamoDBClient({}));
const TableName = process.env.TABLE_NAME || 'carrito-cleanmarket';
const headers = {'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'Content-Type','Access-Control-Allow-Methods':'GET,POST,DELETE,OPTIONS','Content-Type':'application/json'};
const reply = (statusCode, data) => ({statusCode, headers, body:JSON.stringify(data)});
exports.handler = async event => {
  const method = event.httpMethod;
  if (method === 'OPTIONS') return reply(200, {});
  let body;
  try { body = event.body ? JSON.parse(event.body) : {}; }
  catch { return reply(400, {error:'JSON inválido'}); }
  const userId = method === 'POST' ? body.userId : event.queryStringParameters?.userId;
  if (typeof userId !== 'string' || !/^[\w-]{1,100}$/.test(userId)) return reply(400,{error:'userId inválido'});
  try {
    if (method === 'GET') {
      let all = [], key;
      do {
        const r = await db.send(new QueryCommand({TableName, KeyConditionExpression:'userId = :u AND begins_with(productId, :p)', ExpressionAttributeValues:{':u':userId,':p':'PRODUCT#'}, ConsistentRead:true, ExclusiveStartKey:key}));
        all.push(...(r.Items || [])); key = r.LastEvaluatedKey;
      } while (key);
      const items = all.filter(i => i.expiresAt > Date.now()/1000).map(i=>({...i, productId:i.productId.slice(8)}));
      return reply(200,{items,total:Math.round(items.reduce((s,i)=>s+i.precio*i.cantidad,0)*100)/100});
    }
    const id = String(method === 'POST' ? body.productId ?? '' : event.pathParameters?.productId ?? '');
    if (!/^\d+$/.test(id)) return reply(400,{error:'productId inválido'});
    const Key = {userId,productId:'PRODUCT#'+id};
    if (method === 'DELETE') {
      await db.send(new DeleteCommand({TableName,Key}));
      return reply(200,{message:'Producto quitado del carrito'});
    }
    if (method !== 'POST') return reply(405,{error:'Método no permitido'});
    // POST establece la cantidad; el cliente incrementa leyendo el carrito actual.
    if (typeof body.nombre !== 'string' || !body.nombre.trim() || body.nombre.length>255 || !Number.isFinite(body.precio) || body.precio<=0 || !Number.isInteger(body.cantidad) || body.cantidad<1 || body.cantidad>999) return reply(400,{error:'Nombre, precio o cantidad inválidos'});
    const item = {...Key,nombre:body.nombre,precio:body.precio,cantidad:body.cantidad,version:require('node:crypto').randomUUID(),expiresAt:Math.floor(Date.now()/1000)+86400};
    await db.send(new PutCommand({TableName,Item:item}));
    return reply(200,{message:'Carrito actualizado'});
  } catch (error) { console.error(error); return reply(500,{error:'No se pudo operar el carrito'}); }
};
