# Guía de defensa: EFT ARY1102 · CleanMarket Fintech SpA

La presentación está en `docs/Defensa_EFT_CleanMarket_Cuevas.pptx`: cada diapositiva trae en sus notas el tiempo, qué decir (DI), qué hacer (HAZ) y la transición. Las diapositivas 9 a 11 están ocultas y son para responder preguntas.

La defensa dura **10 minutos** y vale **70 de los 100 puntos**. La pauta fija este reparto:

| Bloque | Tiempo | Indicadores que se juegan |
|---|---|---|
| 1. Arquitectura y decisiones | **2:00** | IE2.2.1 diagrama (10) · IE2.3.1 red y seguridad (15) |
| 2. Aplicación integrada | **3:00** | IE4.3.1 app funcional (10) · IE3.3.1 EKS (15, parte despliegue) |
| 3. Pruebas en vivo | **3:00** | IE3.3.1 recuperación de pod · IE4.2.1 idempotencia (10) · IE3.2.2 HPA (10) |
| 4. Dos preguntas individuales | **2:00** | El indicador al que apunte cada pregunta |

> Lecciones de las evaluaciones anteriores:
> - **EP1:** la presentación quedó incompleta. Practica con cronómetro y respeta los cortes de este guion.
> - **EP2:** los diagramas eran inconsistentes. Usa **un solo diagrama** (el de `docs/arquitectura-to-be.drawio`), con los nombres reales.
> - **EP3:** faltó explicar los flujos y responsabilidades. Recorre el diagrama **flujo por flujo** y di qué hace cada pieza.

---

## Bloque 1: Arquitectura y decisiones (0:00 → 2:00)

**Dos diapositivas, el mismo diagrama.** Están en `docs/arquitectura-to-be.drawio` y usan la misma numeración:
- **Página "Red"** (≈ 50 s): capas, subredes, Security Groups, rutas y Multi-AZ. Con esto cubres IE2.2.1 + IE2.3.1.
- **Página "Flujos"** (≈ 70 s): recorre los números del 1 al 11. Tiene el mismo estilo que el diagrama que le gustó al profesor en la EP3.

Señala con el cursor mientras hablas. Recomendación: empieza por la red y termina en los flujos.

> "CleanMarket es una startup de productos de limpieza que necesita vender online: catálogo administrable, carrito y órdenes, con escalado automático y alta disponibilidad. Elegí **nube pública AWS** con una arquitectura **híbrida**: el CRUD de productos corre en contenedores en **EKS**, y el carrito y las órdenes en **serverless**.
>
> **La red.** Es una VPC 10.36.0.0/22 en dos zonas, con tres capas:
> - **Pública:** dos subredes con el ALB y un NAT Gateway.
> - **Privada de aplicación:** dos subredes con los nodos de EKS y la Lambda que procesa órdenes.
> - **Privada de datos:** dos subredes con RDS MySQL Multi-AZ, sin ninguna ruta a Internet.
>
> Cada capa solo acepta tráfico de la anterior. El ALB recibe el 80. Los pods aceptan 3001 a 3004 solo desde el ALB. MySQL acepta el 3306 solo desde los pods y desde la Lambda Process-Order.
>
> **Flujo síncrono 1, productos.** El sitio está en **S3** y llama a **API Gateway**. API Gateway envía `/api/products` al **ALB**, que reparte por método HTTP: GET a get-products, POST a create, PUT a update y DELETE a delete. Cada pod lee o escribe en **RDS**.
>
> **Flujo síncrono 2, carrito.** API Gateway invoca la **Lambda Cart**, que guarda el carrito en **DynamoDB** con un TTL de 24 horas.
>
> **Flujo asíncrono, órdenes.** **Create-Order**:
> 1. calcula el total desde el carrito;
> 2. guarda la orden como **pendiente**;
> 3. la publica en **SQS**;
> 4. responde **202** con el orderId.
>
> Después, **Process-Order** consume la cola, inserta la orden en RDS, limpia el carrito y marca **procesado**. El sitio consulta el estado y solo entonces muestra 'Su pedido fue procesado'.
>
> **Observabilidad.** **CloudWatch** reúne todo en un dashboard con alarmas por correo."

**Si sobra tiempo:** "Reconozco un punto único de falla: hay un solo NAT, en la zona 1a. En producción pondría uno por zona."

---

## Bloque 2: Aplicación integrada (2:00 → 5:00)

| Tiempo | Dónde | Qué haces | Qué dices |
|---|---|---|---|
| 0:20 | Sitio S3 | Lo abres; muestras la sesión de laboratorio | "Frontend estático en S3; toda llamada va al stage HTTPS de API Gateway." |
| 0:40 | Sitio | **Creas** un producto, lo **editas** y lo **eliminas** | "Cada operación es un pod distinto detrás del ALB, y los cambios quedan en MySQL." |
| 0:25 | API Gateway | Recursos: `/api/products` (HTTP → ALB) y `/api/cart`, `/api/orders` (Lambda) | "Una sola puerta de entrada que rutea a EKS o a Lambda." |
| 0:45 | Sitio | Agregas 2 productos, muestras el total, quitas uno y **compras** | "El 202 es una **recepción pendiente**; aún no está confirmado. Ahora Process-Order lo saca de la cola." → aparece **"Su pedido fue procesado"** |
| 0:30 | CloudShell | `bash scripts/demo.sh orden <ORD-…> <sesión>` | "El mismo orderId tiene una fila en RDS, estado `procesado` en DynamoDB y su línea en el log de Process-Order." |
| 0:20 | Consola EKS / CloudShell | `bash scripts/demo.sh eks` | "Cuatro Deployments con dos réplicas cada uno, repartidos en las dos zonas, con imágenes desde ECR." |

> **Clave para el 100 % de IE4.3.1:** explica la diferencia entre **pendiente** (la orden está en la cola) y **procesado** (Process-Order ya la persistió en RDS).

---

## Bloque 3: Pruebas en vivo (5:00 → 8:00)

### 3a. Recuperación de un pod (≈ 1:15) · IE3.3.1
```bash
bash scripts/evidence/33-recuperacion.sh
```
Mientras corre:
> "Elimino **un** pod de get-products, sin borrar el Deployment ni usar `--force`, y sigo consultando la API cada 250 ms.
>
> El **ReplicaSet** ve 1 réplica de 2 y crea otro pod. El scheduler lo pone en la misma zona por la regla de distribución. Cuando la **readinessProbe** `/health` responde, el pod entra a los endpoints y el ALB lo registra como target.
>
> El pod eliminado tiene un preStop de 15 segundos. Así el ALB alcanza a retirarlo (deregistration delay de 15 s) antes de que el contenedor se cierre. Mientras tanto, la otra réplica atiende."

Lee el resultado: **UID original → UID nuevo, segundos y errores HTTP**. Mi registro previo: reemplazo listo en **17,17 s**, 103 consultas y **0 errores**.
> "Esto prueba la autorreparación de un pod. **No** equivale a perder una zona completa."

### 3b. Idempotencia de órdenes (≈ 1:15) · IE4.2.1
```bash
bash scripts/evidence/34-idempotencia.sh --replay
```
> "Reenvío por SQS **el mismo evento original**, con el mismo orderId y el mismo contenido. Muestro la consulta SQL antes y después: sigue habiendo **una sola fila**. El nuevo messageId aparece en CloudWatch, así que Process-Order sí lo procesó.
>
> No se duplica porque `order_id` es **UNIQUE** y el INSERT usa `ON DUPLICATE KEY`.
>
> SQS estándar entrega **al menos una vez**:
> - mientras Process-Order trabaja, el mensaje queda **invisible 360 s**, que son seis veces el timeout de 60 s;
> - si la función falla, el mensaje reaparece y se reintenta;
> - después de **3 recepciones** fallidas pasa a la **DLQ** y salta una alarma.
>
> Ojo: un **nuevo POST** genera **otro orderId**. Eso es otra compra, no esta prueba."

### 3c. HPA (≈ 0:30, solo mostrar; la carga se hizo antes) · IE3.2.2
```bash
kubectl -n cleanmarket get hpa
```
Luego abre `evidencias/hpa-<fecha>.md` (tabla antes/durante/después):
> "El HPA tiene un objetivo de 70 % de CPU sobre el request de 100m, con 2 a 5 réplicas. En mi registro del 8 de diciembre, con 48 clientes por API Gateway, la CPU llegó a 248 %. Las réplicas subieron de 2 a 5 y volvieron a 2 después de la ventana de 60 s, con 22.790 respuestas OK y solo 2 errores al inicio.
>
> Eso escala **pods**, no nodos. El Node Group va de 2 a 4 nodos t3.medium: es el límite de capacidad. Sin evidencia propia, no afirmo que se hayan agregado nodos.
>
> En Lambda escala la **concurrencia**: cada función tiene 5 de concurrencia reservada, y el trigger de SQS usa como máximo 2 consumidores para no agotar las conexiones de MySQL."

---

## Bloque 4: Preguntas (8:00 → 10:00): respuestas cortas por indicador

Responde en **20 segundos como máximo**: afirmación, luego evidencia, luego límite.

### IE2.2.1 · Diagrama
- **¿Dónde está el NAT y por qué uno?** En la subred pública **pub-a, zona 1a**. Es único para ahorrar presupuesto del lab. Es un punto único de falla para la salida de ambas subredes APP; en producción va uno por zona.
- **¿Qué flujo es síncrono y cuál asíncrono?** Productos, carrito y el POST de órdenes son síncronos. El procesamiento de la orden (SQS → Process-Order → RDS) es asíncrono.
- **¿Por qué el endpoint de DynamoDB solo en la tabla APP?** Porque Process-Order, que vive en APP, escribe en DynamoDB. Así ese tráfico no pasa por el NAT ni sale a Internet. La capa DATA no necesita DynamoDB.

### IE2.3.1 · Red y seguridad
- **¿Por qué /22 y /25?** /22 son 1.024 direcciones. Seis /25 de 128 dejan espacio para pods (el VPC CNI usa IP de la VPC) y un bloque /25 libre para crecer.
- **¿Cómo cargaste la base si es privada?** Con un **Job dentro del clúster**, en la capa APP, que es el único origen autorizado junto a la Lambda. Desde CloudShell el 3306 no responde: lo muestro con `demo.sh seguridad`.
- **¿Qué restricciones de IAM tiene el lab?** No puedo crear roles: el clúster, los nodos y las tres Lambdas usan **LabRole**. En producción usaría un rol por función con mínimo privilegio (está en el anexo del informe) y Secrets Manager para la clave de la base.
- **¿Qué pasa si alguien llama la API directo?** No hay autenticación; `userId` solo identifica la sesión. Mitigación: Cognito o un autorizador JWT, más WAF.

### IE3.2.2 · Escalabilidad y alta disponibilidad
- **¿Cómo calcula el HPA?** Réplicas deseadas = réplicas actuales × (CPU actual / objetivo), redondeado hacia arriba, entre 2 y 5. Lee la CPU desde metrics-server cada ~15 s.
- **¿Pods vs nodos?** El HPA crea pods en los nodos existentes. Agregar **nodos** requiere el Cluster Autoscaler y pods en estado Pending. Mi prueba demuestra pods.
- **¿Qué pasa si cae la zona 1a?** RDS hace failover a la standby de 1b (cambio de DNS en 1–2 min). El ALB y los pods de 1b siguen atendiendo. La salida a Internet se pierde, porque el NAT está en 1a.
- **¿Concurrencia de Lambda?** Cada solicitud simultánea usa un entorno de ejecución. La reservada (5) garantiza y limita la capacidad. La provisionada mantendría entornos calientes, pero no la uso.

### IE3.3.1 · EKS
- **¿Quién recrea el pod?** El **controlador de ReplicaSet**, que compara el estado deseado (2) con el real.
- **¿Por qué hubo (o no) errores?** El preStop, el deregistration delay y la segunda réplica permiten retirar tráfico antes de cerrar el pod. Si hubo errores, fueron solicitudes que llegaron justo durante el retiro del target.
- **¿Por qué amd64?** Los nodos son t3.medium x86_64; una imagen ARM no arrancaría en ellos.

### IE4.2.1 · Desacoplamiento
- **¿Por qué SQS y no llamar directo a Process-Order?** Create-Order responde sin esperar a MySQL. La cola absorbe picos, reintenta y aísla fallas: si RDS cae, las órdenes esperan en la cola o pasan a la DLQ en vez de perderse.
- **¿Por qué 360 s de visibilidad?** AWS recomienda al menos 6 veces el timeout de la función (60 s), para que un mensaje no reaparezca mientras todavía se procesa.

### IE4.3.1 · Integración
- **¿Cuándo dice "Su pedido fue procesado"?** Solo cuando `GET /api/orders/{id}` devuelve `procesado`. Eso lo escribe Process-Order **después** de persistir en RDS.

### Si no sabes
"No lo medí en este laboratorio; lo validaría así: …" **Nunca inventes una cifra.**
