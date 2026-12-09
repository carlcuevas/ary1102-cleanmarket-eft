// CleanMarket: one effective base URL for all routes.
const config=window.CLEANMARKET_CONFIG||{};
const API_BASE=(config.apiBase||'').replace(/\/$/,'');
const cloud=config.serverlessEnabled===true;
let userId=localStorage.getItem('cleanmarket-session');
if(!userId) { userId='session-'+(globalThis.crypto?.randomUUID?.()||Date.now().toString(36)+Math.random().toString(36).slice(2)); localStorage.setItem('cleanmarket-session',userId); }
let cart=[], busy=false;
const $=id=>document.getElementById(id);
const pesos=n=>'$'+Number(n).toLocaleString('es-CL');
async function request(path,method='GET',data) {
  const r=await fetch(API_BASE+path,{method,headers:{'Content-Type':'application/json'},...(data===undefined?{}:{body:JSON.stringify(data)})});
  const text=await r.text(); let result;
  try {result=text ? JSON.parse(text) : {};} catch {throw new Error('La API no devolvió JSON; revise API Gateway y sus rutas');}
  if(!r.ok) { const error=new Error(result.error||'Error HTTP '+r.status); error.data=result; throw error; }
  return result;
}
function mostrarMensaje(texto,tipo) { $('mensaje').textContent=texto; $('mensaje').className=tipo==='exito'?'mensaje-exito':'mensaje-error'; }
function button(label,action) {const b=document.createElement('button');b.type='button';b.textContent=label;b.onclick=action;return b;}
async function cargarProductos() {
  try {renderizarTabla(await request('/api/products'));} catch(e){mostrarMensaje(e.message,'error');}
}
function renderizarTabla(productos) {
  const tbody=$('productos-body');tbody.replaceChildren();
  for(const p of productos) {
    const tr=document.createElement('tr');
    for(const value of [p.id,p.nombre,p.descripcion||'-',pesos(p.precio),p.stock,p.categoria||'-']) {const td=document.createElement('td');td.textContent=value;tr.appendChild(td);}
    const td=document.createElement('td');
    td.appendChild(button('Editar',()=>editarProducto(p)));
    td.appendChild(button('Eliminar',()=>eliminarProducto(p.id)));
    const add=button('Agregar al carrito',()=>agregarCarrito(p));add.disabled=!cloud;td.appendChild(add);
    tr.appendChild(td);tbody.appendChild(tr);
  }
}
async function guardarProducto(event) {
  event.preventDefault();const id=$('producto-id').value;
  const datos={nombre:$('nombre').value,descripcion:$('descripcion').value,precio:Number($('precio').value),stock:Number($('stock').value),categoria:$('categoria').value};
  try {await request('/api/products'+(id?'/'+id:''),id?'PUT':'POST',datos);cancelarEdicion();await cargarProductos();mostrarMensaje('Producto guardado','exito');} catch(e){mostrarMensaje(e.message,'error');}
}
function editarProducto(p) {for(const k of ['nombre','descripcion','precio','stock','categoria']) $(k).value=p[k]??'';$('producto-id').value=p.id;$('form-titulo').textContent='Editar producto '+p.id;}
function cancelarEdicion() {$('producto-form').reset();$('producto-id').value='';$('form-titulo').textContent='Nuevo Producto';}
async function eliminarProducto(id) {if(!confirm('¿Eliminar este producto?'))return;try{await request('/api/products/'+id,'DELETE');await cargarProductos();}catch(e){mostrarMensaje(e.message,'error');}}
async function cargarCarrito() {
  if(!cloud)return;
  try {
    const r=await request('/api/cart?userId='+encodeURIComponent(userId));cart=r.items;
    $('carrito-lista').replaceChildren();
    for(const i of cart) {const li=document.createElement('li');li.textContent=i.nombre+' × '+i.cantidad+' = '+pesos(i.precio*i.cantidad)+' ';li.appendChild(button('Quitar',()=>quitarCarrito(i.productId)));$('carrito-lista').appendChild(li);}
    $('carrito-total').textContent=pesos(r.total);
  }catch(e){mostrarMensaje(e.message,'error');}
}
async function agregarCarrito(p) {
  if(busy)return;
  try {
    // Read current state rather than incrementing stale browser state.
    const r=await request('/api/cart?userId='+encodeURIComponent(userId));
    const old=r.items.find(i=>i.productId===String(p.id));
    await request('/api/cart','POST',{userId,productId:String(p.id),nombre:p.nombre,precio:Number(p.precio),cantidad:(old?.cantidad||0)+1});await cargarCarrito();
  }catch(e){mostrarMensaje(e.message,'error');}
}
async function quitarCarrito(id) {if(busy)return;try{await request('/api/cart/'+encodeURIComponent(id)+'?userId='+encodeURIComponent(userId),'DELETE');await cargarCarrito();}catch(e){mostrarMensaje(e.message,'error');}}
async function comprar() {
  if(busy||!cloud)return;busy=true;$('btn-comprar').disabled=true;
  try {
    const order=await request('/api/orders','POST',{userId});
    localStorage.setItem('cleanmarket-order',order.orderId);
    $('orden-estado').textContent='Pedido '+order.orderId+' recibido; procesamiento pendiente.';
    await seguirOrden(order.orderId);
  } catch(e) {
    if(e.data?.orderId)localStorage.setItem('cleanmarket-order',e.data.orderId);
    $('orden-estado').textContent=e.message;
  } finally {busy=false;$('btn-comprar').disabled=!cloud;}
}
async function seguirOrden(id, attempts=30) {
  for(let i=0;i<attempts;i++) {
    const state=await request('/api/orders/'+encodeURIComponent(id)+'?userId='+encodeURIComponent(userId));
    if(state.estado==='procesado') { $('orden-estado').textContent='Su pedido fue procesado. Orden: '+id;await cargarCarrito();return true; }
    $('orden-estado').textContent='Pedido '+id+': '+state.estado+'. Aún no se confirma procesamiento.';
    if(i+1<attempts)await new Promise(resolve=>setTimeout(resolve,2000));
  }
  $('orden-estado').textContent='El pedido sigue pendiente. Consulte su estado más tarde; no repita la compra.';
  return false;
}
async function consultarUltimaOrden() {
  if(!cloud)return;
  const id=localStorage.getItem('cleanmarket-order');
  if(!id){$('orden-estado').textContent='No hay pedidos registrados en esta sesión.';return;}
  try{await seguirOrden(id,1);}catch(e){$('orden-estado').textContent=e.message;}
}
document.addEventListener('DOMContentLoaded',async()=>{
  $('sesion').textContent='Sesión de laboratorio: '+userId;
  $('modo-local').textContent=cloud?'':'Modo local: permite probar CRUD; carrito y órdenes requieren los servicios AWS.';
  $('btn-comprar').disabled=!cloud;$('btn-estado').disabled=!cloud;
  await cargarProductos();if(cloud){await cargarCarrito();await consultarUltimaOrden();}
});
