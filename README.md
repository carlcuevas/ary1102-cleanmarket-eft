<div align="center">

# CleanMarket Fintech SpA · Plataforma cloud híbrida en AWS

**E-commerce de higiene y limpieza: CRUD de productos en Amazon EKS, carrito y órdenes serverless, desplegado como código en AWS Academy Learner Lab.**

*Evaluación Final Transversal · ARY1102 Arquitectura Cloud · Duoc UC · 2026*
*Carlos Rodrigo Cuevas Núñez*

</div>

---

## Arquitectura TO-BE

Un solo diagrama ([`docs/arquitectura-to-be.drawio`](docs/arquitectura-to-be.drawio)) con dos páginas que usan la misma numeración y el mismo estilo que el diagrama de la defensa EP3:

**1 · Flujos de la aplicación**

![Arquitectura TO-BE: flujos](docs/arquitectura-to-be-flujos.png)

**2 · Red, seguridad y alta disponibilidad** (VPC /22, 6 subredes, Security Groups, rutas, Multi-AZ)

![Arquitectura TO-BE: red](docs/arquitectura-to-be-red.png)

```mermaid
flowchart LR
  U([Cliente]) -->|HTTPS| S3[S3 Static Website<br/>HTML · CSS · JS]
  U -->|HTTPS /api/*| API[API Gateway REST<br/>stage prod]
  subgraph VPC["VPC 10.36.0.0/22 · us-east-1a / 1b"]
    subgraph PUB["Públicas"]
      ALB[ALB cleanmarket-alb]
    end
    subgraph APP["Privadas APP"]
      EKS[EKS · 4 Deployments x2<br/>get / create / update / delete<br/>HPA 2–5]
      PO[Lambda Process-Order]
    end
    subgraph DATA["Privadas DATA"]
      RDS[(RDS MySQL Multi-AZ)]
    end
  end
  API -->|/api/products| ALB -->|por método HTTP| EKS --> RDS
  API -->|/api/cart| CART[Lambda Cart] --> DDB[(DynamoDB<br/>carrito + estado · TTL)]
  API -->|/api/orders| CO[Lambda Create-Order] --> DDB
  CO -->|publica| SQS[[SQS cleanmarket-ordenes]] -->|lote 1, máx 2| PO --> RDS
  PO -->|VPC Endpoint| DDB
  SQS -. 3 fallos .-> DLQ[[DLQ]]
```

| Capa | Servicio | Responsabilidad |
|---|---|---|
| Frontend | S3 Static Website | Sitio HTML/CSS/JS. `js/config.js` apunta al stage HTTPS |
| API | API Gateway REST `prod` | Una sola URL; `/api/products` → ALB; `/api/cart` y `/api/orders` → Lambda; CORS; throttling |
| Productos | ALB + EKS (4 microservicios Node.js 22) | GET→get-products:3001, POST→create:3002, PUT→update:3003, DELETE→delete:3004, sobre MySQL |
| Carrito | Lambda `procesar-carrito` + DynamoDB | Agregar/establecer, quitar y consultar; ítems `PRODUCT#id` con TTL de 24 h |
| Órdenes | Lambda `crear-orden` → SQS → Lambda `procesar-orden` | Total, estado `pendiente` (202), cola, persistencia idempotente en RDS y estado `procesado` |
| Datos | RDS MySQL Multi-AZ · DynamoDB | Productos y órdenes (`order_id` UNIQUE) · carrito y estados (`ORDER#id`, TTL 30 días) |
| Red | VPC /22, 6 subredes /25, IGW, 1 NAT, 3 tablas de rutas, 4 SG, VPC Endpoint | Segmentación pública / APP / DATA ([matriz de tráfico](docs/MATRIZ-TRAFICO.md)) |
| Observabilidad | CloudWatch + SNS | Dashboard, alarmas (DLQ, errores Lambda, 5XX, targets, RDS, antigüedad de la cola), logs del plano de control |

## Desplegar (CloudShell del Learner Lab)

```bash
git clone https://github.com/carlcuevas/ary1102-cleanmarket-eft.git && cd ary1102-cleanmarket-eft
ALARM_EMAIL=tu@correo.cl ./up.sh          # 00 → 12 y verify (60-75 min la primera vez)
```

| Comando | Para qué |
|---|---|
| `./up.sh` | Despliega todo; si se corta, retoma desde el paso que falló |
| `./up.sh verify` | Verificación por indicador de la pauta; deja `evidencias/verify-<fecha>.log` |
| `./up.sh evidence` | Snapshot de red y seguridad, E2E, HPA, recuperación de pod, idempotencia y resumen |
| `./up.sh pause` / `resume` | Apaga los nodos / reanuda una sesión (RDS, nodos, trigger) y verifica |
| `./up.sh status` | Nodos, pods, HPA y trigger SQS |
| `./up.sh destroy` | Elimina todos los recursos en orden inverso (pide escribir BORRAR; 25-40 min, retomable) |
| `bash scripts/demo.sh red\|seguridad\|eks\|serverless\|orden` | Vistas cortas para la defensa |

Guías: [Runbook del laboratorio y capturas](docs/RUNBOOK.md) · [Guía de defensa](docs/DEFENSA.md) · [Matriz de tráfico y puntos únicos de falla](docs/MATRIZ-TRAFICO.md)

## Pruebas de la pauta

| Prueba | Script | Qué deja |
|---|---|---|
| Flujo integrado (IE4.3.1) | `scripts/evidence/31-e2e.sh` | JSON con cada llamada, `orderId` y su fila en RDS |
| HPA bajo carga (IE3.2.2) | `scripts/evidence/32-hpa.sh` | JSON + CSV + tabla antes/durante/después, contexto (requests, límites, Node Group) |
| Recuperación de un pod (IE3.3.1) | `scripts/evidence/33-recuperacion.sh` | UID original y nuevo, segundos de recuperación, consultas HTTP |
| Idempotencia (IE4.2.1) | `scripts/evidence/34-idempotencia.sh [--replay]` | Evento original, SQL antes/después (1 fila), `messageId` en CloudWatch |

Las pruebas de carga, recuperación e idempotencia usan los scripts `tests/` del paquete docente EFT v3.

### Resultados obtenidos (8 de diciembre de 2026, cuenta 925474618693)

| Prueba | Resultado | Registro |
|---|---|---|
| Verificación completa | TODO OK, 0 advertencias | `evidencias/verify-20261209T001135Z.log` |
| Flujo integrado | 18 comprobaciones OK, orden `ORD-f9497504…` con 1 fila en RDS | `evidencias/e2e-20261208T221804Z.json` |
| HPA de get-products | 2 → 5 → 2 réplicas, CPU máx. 248 %, 22.790 OK / 2 errores | `evidencias/hpa-20261208T221811Z.*` |
| Recuperación de un pod | Reemplazo Ready en 17,17 s, 103 consultas, 0 errores | `evidencias/recuperacion-20261208T222730Z.*` |
| Idempotencia | Mismo `orderId` reenviado 2 veces: 1 fila, total 3990, DLQ 0 | `evidencias/idempotencia-*.json` |

Las capturas de consola están en `evidencias/capturas/` y el informe técnico en `docs/informe/`.

## Estructura

```text
app/          microservicios/ (4, Node 22) · lambda/ (3, Node 22) · frontend/ · sql/init.sql   ← código del paquete EFT v3
k8s/          Job de carga SQL · plantilla Deployment+Service+HPA · Ingress ALB por método
scripts/      00 → 12 (infraestructura como código con AWS CLI, kubectl y Helm) · 99-destroy · verify · demo · nodes · evidence/
tests/        e2e.py · architecture.py (carga/recuperación) · idempotency.py · flows.test.cjs
docs/         diagrama TO-BE · runbook · guía de defensa · matriz de tráfico · informe/
evidencias/   registros fechados generados en el laboratorio · capturas/ de consola y terminal
```

## Diferencias con la guía docente (y por qué)

| Guía docente | Este repo | Motivo |
|---|---|---|
| Scripts `scripts/lab/*.py` con `--profile learner-lab` | Scripts bash re-ejecutables para CloudShell, sin perfil | CloudShell usa las credenciales del lab sin perfil nombrado |
| ALB con EKS Auto Mode | AWS Load Balancer Controller (Helm) | Auto Mode depende de permisos que el Learner Lab no garantiza; el controlador ya funcionó en la EP3 |
| `create-api.py` (crea una API nueva cada vez) | OpenAPI importado con `put-rest-api` | Se puede volver a ejecutar sin duplicar APIs |
| Usuario maestro de la RDS en la app | `admin` solo para la carga; `alumno` con DML para la app | Mínimo privilegio |
| Lambdas x86_64 | Lambdas arm64 (Graviton) | Menor precio por GB-s; el código es JavaScript puro |

Se mantienen sin cambios: el código de la aplicación, el esquema SQL, los nombres de namespace, Deployments y HPA, los parámetros del HPA (2–5, 70 %), la cola (360 s, 3 intentos), la concurrencia (5 reservada, 2 en el trigger) y las pruebas.

## Seguridad y límites reconocidos

- La RDS es privada, cifrada y Multi-AZ. La capa DATA no tiene ruta a Internet y la base solo acepta el 3306 desde SG-EKS y SG-Lambda.
- EBS, RDS, SQS y S3 están cifrados; DynamoDB cifra por defecto.
- Las claves están en `.secrets.env` (fuera de Git) y nunca se escriben en `evidencias/`.
- **Límites del laboratorio:**
  - `LabRole` es compartido; no se pueden crear roles.
  - La API no tiene autenticación: `userId` es una sesión, no una identidad.
  - Hay un solo NAT, en la zona 1a: es punto único de falla.
  - El ALB y el sitio usan HTTP; para HTTPS se propone CloudFront + ACM.
