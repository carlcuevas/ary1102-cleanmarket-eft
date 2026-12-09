const mysql = require('mysql2/promise');
const { DynamoDBClient } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, UpdateCommand, DeleteCommand } = require('@aws-sdk/lib-dynamodb');
const db = DynamoDBDocumentClient.from(new DynamoDBClient({}));
const TableName = process.env.TABLE_NAME || 'carrito-cleanmarket';
exports.handler = async event => {
  for (const record of event.Records) {
    const order=JSON.parse(record.body);
    if(!order.orderId || !order.userId || !Array.isArray(order.items) || !order.items.length || !Number.isFinite(order.total)) throw new Error('Orden inválida');
    let connection;
    try {
      connection=await mysql.createConnection({host:process.env.DB_HOST,user:process.env.DB_USER,password:process.env.DB_PASS,database:process.env.DB_NAME||'cleanmarket',port:Number(process.env.DB_PORT||3306)});
      // UNIQUE(order_id) makes SQS redeliveries idempotent in RDS.
      await connection.execute('INSERT INTO ordenes (order_id,user_id,total,estado,items,processed_at) VALUES (?,?,?,\'procesado\',?,NOW()) ON DUPLICATE KEY UPDATE order_id=order_id',[order.orderId,order.userId,order.total,JSON.stringify(order.items)]);
    } finally { if(connection) await connection.end(); }
    for(const item of order.items) {
      try {
        await db.send(new DeleteCommand({TableName,Key:{userId:order.userId,productId:item.productId},ConditionExpression:'#v = :v',ExpressionAttributeNames:{'#v':'version'},ExpressionAttributeValues:{':v':item.version}}));
      } catch(error) { if(error.name!=='ConditionalCheckFailedException') throw error; }
    }
    // Publish success only after RDS persistence and cart cleanup have completed.
    await db.send(new UpdateCommand({TableName,Key:{userId:order.userId,productId:'ORDER#'+order.orderId},UpdateExpression:'SET estado = :s, processedAt = if_not_exists(processedAt, :t)',ExpressionAttributeValues:{':s':'procesado',':t':new Date().toISOString()}}));
    console.log(JSON.stringify({orderId:order.orderId,messageId:record.messageId||null,estado:'procesado'}));
  }
  // This return acknowledges SQS; the browser obtains status through GET /api/orders/{orderId}.
  return {processed:event.Records.length};
};
