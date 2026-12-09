# Matriz de tráfico y segmentación — CleanMarket EFT

Diseño de red: VPC `10.36.0.0/22` en `us-east-1a` y `us-east-1b`, con 6 subredes `/25` de 128 direcciones (123 utilizables).

| Capa | Subred | CIDR | AZ | Tabla de rutas | Ruta por defecto | Qué aloja |
|---|---|---|---|---|---|---|
| Pública | cleanmarket-pub-a | 10.36.0.0/25 | us-east-1a | cleanmarket-rt-public | 0.0.0.0/0 → IGW | ALB (nodo a), **NAT Gateway único** |
| Pública | cleanmarket-pub-b | 10.36.0.128/25 | us-east-1b | cleanmarket-rt-public | 0.0.0.0/0 → IGW | ALB (nodo b) |
| Privada APP | cleanmarket-app-a | 10.36.1.0/25 | us-east-1a | cleanmarket-rt-app | 0.0.0.0/0 → NAT · prefix list DynamoDB → VPC Endpoint | Nodos EKS, pods, ENI de Process-Order |
| Privada APP | cleanmarket-app-b | 10.36.1.128/25 | us-east-1b | cleanmarket-rt-app | ídem | Nodos EKS, pods, ENI de Process-Order |
| Privada DATA | cleanmarket-data-a | 10.36.2.0/25 | us-east-1a | cleanmarket-rt-data | **sin ruta a Internet** (solo `local`) | RDS MySQL (primaria o standby) |
| Privada DATA | cleanmarket-data-b | 10.36.2.128/25 | us-east-1b | cleanmarket-rt-data | ídem | RDS MySQL (standby o primaria) |

## Matriz origen → destino → puerto

**Regla:** cada capa acepta tráfico solo de la capa anterior. La fuente de verdad es `scripts/01-network.sh`. La tabla real, leída desde AWS, la genera `scripts/evidence/30-snapshot.sh` (archivo `06-matriz-trafico.md`).

| # | Origen | Destino | Protocolo/puerto | Control que lo permite | Flujo |
|---|---|---|---|---|---|
| 1 | Navegador | S3 Static Website | HTTP 80 / HTTPS 443 (endpoint REST de S3) | Política del bucket: solo `s3:GetObject` | Carga del frontend |
| 2 | Navegador | API Gateway `prod` | HTTPS 443 | Endpoint regional público, CORS, throttling 300/600 | Todas las llamadas `/api/*` |
| 3 | API Gateway | ALB `cleanmarket-alb` | HTTP 80 | **SG-ALB**: 80 desde 0.0.0.0/0 | Productos (HTTP_PROXY) |
| 4 | ALB | Pods EKS (IP) | TCP 3001–3004 | **SG-EKS**: 3001–3004 solo desde SG-ALB | GET→3001, POST→3002, PUT→3003, DELETE→3004 |
| 5 | Pods EKS | RDS MySQL | TCP 3306 | **SG-RDS**: 3306 solo desde SG-EKS | CRUD de productos |
| 6 | Process-Order (ENI en APP) | RDS MySQL | TCP 3306 | **SG-RDS**: 3306 solo desde SG-Lambda | Persistir la orden (idempotente) |
| 7 | Process-Order (ENI en APP) | DynamoDB | HTTPS 443 | **VPC Endpoint Gateway** en rt-app (no usa el NAT) | Limpiar el carrito y marcar `procesado` |
| 8 | API Gateway | Lambda Cart / Create-Order | Invocación AWS | Permiso `lambda:InvokeFunction` solo para `execute-api …/*/*/api/*` | Carrito y órdenes |
| 9 | Cart / Create-Order (fuera de VPC) | DynamoDB / SQS | HTTPS 443 (endpoints regionales) | IAM (LabRole) | Carrito, estado `pendiente`, publicar orden |
| 10 | SQS | Process-Order | Event source mapping (Lambda consulta la cola) | Lote 1, máx. 2 consumidores, visibilidad 360 s, DLQ tras 3 intentos | Procesamiento asíncrono |
| 11 | Nodos EKS (APP) | ECR, plano de control EKS, CloudWatch | HTTPS 443 | rt-app → NAT → IGW | Descarga de imágenes, kubelet, logs |
| 12 | Pods EKS ↔ pods EKS | — | Todos | **SG-EKS**: autorreferencia | Tráfico interno del clúster, DNS, metrics-server |
| — | Internet | RDS MySQL | 3306 | **Denegado**: RDS privada (`PubliclyAccessible=false`), DATA sin ruta a Internet, SG sin CIDR | Se prueba en `verify.sh` y `demo.sh seguridad` |
| — | Cualquiera | SG-Lambda | — | **Sin reglas de entrada** | Process-Order no recibe conexiones |

## Acceso autorizado a la RDS privada

- La base no tiene IP pública y sus subredes no tienen ruta a Internet. Desde CloudShell, el puerto 3306 no responde; `verify.sh` lo comprueba.
- La carga inicial (`init.sql`) y las consultas de evidencia se hacen **desde dentro de la capa APP**:
  - el Job `init-db` del paso 5;
  - `kubectl exec deploy/get-products` en las pruebas de idempotencia y en `demo.sh orden`.
- Usuarios: `admin`, solo para el Job de carga, y `alumno`, el usuario de la app con `SELECT, INSERT, UPDATE, DELETE` y sin DDL.
- Las claves se guardan en `.secrets.env` (fuera de Git), en un Secret de Kubernetes y en las variables de entorno de Process-Order. Para producción se propone Secrets Manager.

## Puntos únicos de falla (identificados para el informe)

| Componente | Por qué es punto único | Impacto si falla | Mitigación propuesta |
|---|---|---|---|
| NAT Gateway único en `us-east-1a` | La salida a Internet de ambas subredes APP pasa por él | Si falla el NAT o la AZ 1a, **ambas** subredes APP pierden la salida: los nodos no descargan imágenes nuevas desde ECR ni envían métricas o logs. Los pods que ya corren siguen atendiendo. Process-Order no se ve afectado, porque solo usa RDS (dentro de la VPC) y DynamoDB (por el endpoint); el sondeo de SQS y sus logs los hace el servicio Lambda. | Un NAT por AZ, con su tabla de rutas por AZ (+≈ US$33/mes) |
| Región única `us-east-1` | Todo el despliegue está en una región | Caída regional = servicio caído | Fuera de alcance; respaldos de RDS y PITR de DynamoDB |
| `LabRole` compartido | Un solo rol para nodos, clúster y las 3 Lambdas | Una función comprometida tiene permisos de todas | Un rol de mínimo privilegio por función (no se puede crear en el Learner Lab) |
| RDS `db.t3.micro` | Pocas conexiones simultáneas | Picos de Process-Order o de pods saturan conexiones | Máx. 2 consumidores SQS y concurrencia reservada; RDS Proxy en producción |
| API sin autenticación | `userId` identifica la sesión, no autentica | Cualquiera puede invocar `/api/*` | Cognito o autorizador JWT, WAF y planes de uso |
