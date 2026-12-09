# Runbook del laboratorio — CleanMarket EFT (ARY1102)

Orden de trabajo en AWS Academy Learner Lab, de principio a fin. Todo se ejecuta desde **AWS CloudShell** (`us-east-1`). Cada bloque indica el tiempo aproximado y qué evidencia deja.

> Regla de oro de la pauta: **toda evidencia debe tener fecha y los recursos de TU entorno**. Los scripts escriben todo en `evidencias/` con fecha UTC en el nombre. No uses resultados del material docente.

---

## Sesión 1: despliegue (≈ 75–90 min)

1. **Start Lab** → espera el círculo verde → **AWS** → abre **CloudShell**.
2. Trae el repo a CloudShell y lanza el despliegue completo:
   ```bash
   # Opción A (si ya lo subiste a GitHub)
   git clone https://github.com/carlcuevas/ary1102-cleanmarket-eft.git
   # Opción B: Actions → Upload file → ary1102-cleanmarket-eft.zip
   unzip -q ary1102-cleanmarket-eft.zip
   cd ary1102-cleanmarket-eft && chmod +x up.sh scripts/*.sh scripts/evidence/*.sh
   ALARM_EMAIL=carl.cuevasn@duocuc.cl ./up.sh
   ```
   - Corre en segundo plano y muestra el avance. Si cierras la pestaña, `./up.sh` vuelve a mostrarlo.
   - Si un paso falla, revisa `logs/NN.log`, corrige y vuelve a ejecutar `./up.sh`: continúa desde ese paso.
   - **Confirma el correo de SNS** que te llega ("AWS Notification - Subscription Confirmation").
3. Mientras corre (EKS y RDS tardan 15–20 min), revisa que el diagrama `docs/arquitectura-to-be.drawio` (páginas Flujos y Red) tenga los mismos nombres que se van creando.
4. Al final debe aparecer **TODO OK**. El registro queda en `evidencias/verify-<fecha>.log`.

| Paso | Qué crea | Tiempo |
|---|---|---|
| 00 | Verifica herramientas y LabRole; elige la versión de EKS en soporte estándar | 1 min |
| 01 | VPC /22, 6 subredes, IGW, NAT, 3 tablas de rutas, 4 SG | 3–5 min |
| 02 | RDS MySQL Multi-AZ (inicia la creación y sigue) | 1 min |
| 03 | Clúster EKS + Node Group t3.medium 2–4 | 15–20 min |
| 04 | metrics-server, Container Insights, LB Controller, Cluster Autoscaler | 5 min |
| 05 | Espera RDS y carga `init.sql` desde un Job en la VPC | 5–15 min |
| 06 | 4 imágenes en ECR (amd64, Node 22) | 4–6 min |
| 07 | 4 Deployments ×2, Services, HPA, Ingress → ALB | 4–6 min |
| 08 | DynamoDB + TTL, SQS + DLQ, VPC Endpoint | 1 min |
| 09 | 3 Lambdas Node 22, concurrencia 5, trigger SQS | 2–3 min |
| 10 | API Gateway REST `prod` | 1 min |
| 11 | Sitio en S3 | 1 min |
| 12 | Dashboard, 6–7 alarmas, SNS, logs del plano de control | 1 min |

## Sesión 1 (continuación): evidencias automáticas (≈ 20 min)

```bash
./up.sh evidence        # o cada una por separado:
bash scripts/evidence/30-snapshot.sh      # red, SG, matriz de tráfico real, RDS, EKS, Lambdas (sin secretos)
bash scripts/evidence/31-e2e.sh           # CRUD + carrito + orden + confirmación + fila RDS (IE4.3.1)
bash scripts/evidence/32-hpa.sh           # ~10 min: registro HPA antes/durante/después (IE3.2.2)
bash scripts/evidence/33-recuperacion.sh  # borra 1 pod y mide el reemplazo (IE3.3.1)
bash scripts/evidence/34-idempotencia.sh  # reenvía el mismo evento: 1 sola fila RDS (IE4.2.1)
bash scripts/evidence/35-resumen.sh       # junta todo en evidencias/RESUMEN.md
```

**Mientras corre `32-hpa.sh`**, toma las capturas del HPA "durante": en otra pestaña de CloudShell, `kubectl -n cleanmarket get hpa -w`, y en la consola, el dashboard `cleanmarket-eft`.

Si `32-hpa.sh` dice que **no** se observó escalamiento, **no** lo presentes como prueba. Revisa:
- `kubectl top pods -n cleanmarket` (¿metrics-server entrega datos?);
- si la carga llegó (columna HTTP OK);
- y repite con más carga: `bash scripts/evidence/32-hpa.sh 64 300 300`.

Al terminar, descarga la carpeta para el informe. En CloudShell: **Actions → Download file** → `evidencias.zip`.
```bash
zip -r evidencias.zip evidencias/ && pwd   # ruta para descargar
```

## Capturas de consola (nombres sugeridos, ordenadas por apartado del informe)

Usa capturas legibles, con la **fecha y hora visibles** (barra de tareas o `date` en CloudShell) y sin credenciales. Las que tienen ★ también se muestran en vivo en la defensa.

| Archivo | Qué mostrar | Apartado | Indicador |
|---|---|---|---|
| EFT-01-vpc.png | VPC `cleanmarket-vpc` 10.36.0.0/22 | 1.6 | IE2.3.1 |
| EFT-02-subredes.png | Las 6 subredes con CIDR y AZ (filtro por VPC) | 1.6 | IE2.3.1 ★ |
| EFT-03-rutas.png | 3 tablas de rutas: pública→IGW, app→NAT + endpoint, data solo local | 1.6 | IE2.3.1 ★ |
| EFT-04-nat-igw.png | NAT en pub-a (1a) + IGW attached | 1.6 | IE2.3.1 |
| EFT-05-sg-*.png | Reglas de entrada de SG-ALB, SG-EKS, SG-RDS y SG-Lambda (vacío) | 1.6 / 1.8 | IE2.3.1 ★ |
| EFT-06-rds.png | RDS: Multi-AZ Sí, acceso público No, cifrado, subredes DATA, AZ primaria/standby | 1.6 / 1.8 | IE2.3.1 / IE3.2.2 ★ |
| EFT-07-rds-privada.png | CloudShell: `bash scripts/demo.sh seguridad` (3306 no responde desde afuera; sí desde un pod) | 1.6 | IE2.3.1 ★ |
| EFT-08-endpoint.png | VPC Endpoint DynamoDB (Gateway) asociado a rt-app | 1.6 / 1.11 | IE2.3.1 |
| EFT-09-eks.png | Clúster ACTIVE, versión, subredes APP | 1.9 | IE3.3.1 |
| EFT-10-nodegroup.png | Node Group t3.medium min 2 / max 4, nodos en 1a y 1b | 1.8 | IE3.2.2 |
| EFT-11-ecr.png | Los 4 repositorios `cleanmarket-*` con imágenes y tag | 1.9 | IE3.3.1 ★ |
| EFT-12-pods.png | `bash scripts/demo.sh eks` (pods por nodo/AZ, HPA, imágenes ECR) | 1.9 | IE3.3.1 ★ |
| EFT-13-alb.png | ALB: 2 AZ, listener 80 con 4 reglas por método, target groups healthy | 1.6 / 1.9 | IE2.3.1 / IE3.3.1 |
| EFT-14-hpa-antes/durante/despues.png | `kubectl get hpa -w` en las 3 fases + dashboard | 1.8 | IE3.2.2 ★ |
| EFT-15-recuperacion.png | Salida completa de `33-recuperacion.sh` | 1.9 | IE3.3.1 ★ (en vivo) |
| EFT-16-lambdas.png | Las 3 funciones: Node.js 22, rol LabRole, concurrencia reservada 5 | 1.11 / 1.12 | IE4.2.1 / IE4.3.1 |
| EFT-17-process-order-vpc.png | Process-Order: VPC, subredes APP, SG-Lambda; trigger SQS (lote 1, máx. 2) | 1.11 | IE4.2.1 ★ |
| EFT-18-sqs-dlq.png | Cola: visibilidad 360 s, redrive a DLQ con 3 intentos, cifrado; DLQ en 0 | 1.11 | IE4.2.1 ★ |
| EFT-19-dynamodb.png | Tabla: claves userId/productId, TTL `expiresAt`, ítems `PRODUCT#` y `ORDER#` | 1.12 | IE4.3.1 ★ |
| EFT-20-apigw.png | API `cleanmarket-api`: recursos e integraciones (HTTP→ALB y Lambda), stage prod | 1.12 | IE4.3.1 ★ |
| EFT-21-s3.png | Bucket: hosting estático habilitado, objetos HTML/CSS/JS | 1.12 | IE4.3.1 |
| EFT-22-sitio-*.png | Sitio: catálogo, crear/editar/eliminar, carrito con total, "pendiente" → **"Su pedido fue procesado"** | 1.12 | IE4.3.1 ★ |
| EFT-23-idempotencia.png | Salida de `34-idempotencia.sh` (SQL antes/después = 1 fila, messageId en logs) | 1.11 | IE4.2.1 ★ (en vivo) |
| EFT-24-cloudwatch.png | Dashboard `cleanmarket-eft` + alarmas en OK | 1.2 / 1.8 | IE1.2.2 |
| EFT-25-container-insights.png | Add-on ACTIVE y métricas. Si falla por permisos: el error. Es la excepción de la pauta | 1.8 | IE3.2.2 |
| EFT-26-verify.png | `./up.sh verify` en TODO OK | Anexo | todos |

## Pausar entre sesiones

```bash
./up.sh pause     # nodos a 0 (EKS, NAT, ALB y RDS siguen cobrando presupuesto del lab)
```

Al volver (nueva sesión del lab):
```bash
cd ary1102-cleanmarket-eft && ./up.sh resume    # inicia RDS si el lab la detuvo, nodos, trigger y verify
```

## Día de la defensa (llegar con el entorno ARRIBA)

**30 min antes:**
1. `./up.sh resume` hasta TODO OK.
2. `bash scripts/evidence/34-idempotencia.sh` una vez, para tener un evento fresco guardado en `evidencias/idempotencia.event.json`.
3. Deja abiertas estas pestañas, en este orden:
   - el sitio S3;
   - API Gateway (recursos);
   - EKS (clúster);
   - EC2 → Load Balancers;
   - VPC (subredes y tablas de rutas);
   - RDS;
   - Lambda;
   - SQS;
   - DynamoDB (Explore items);
   - CloudWatch (dashboard);
   - CloudShell (2 pestañas).
4. En CloudShell, deja escritos (sin ejecutar) los dos comandos en vivo:
   ```bash
   bash scripts/evidence/33-recuperacion.sh
   bash scripts/evidence/34-idempotencia.sh --replay
   ```
5. Abre `evidencias/RESUMEN.md` y la tabla del HPA, por si preguntan.

## Problemas frecuentes

| Síntoma | Causa probable | Qué hacer |
|---|---|---|
| 00 avisa que la versión 1.35 no está | El lab ofrece otras versiones | El script usa la más alta en soporte estándar; anótala en el informe |
| `create-cluster` AccessDenied | El lab no permite LabRole como rol del clúster | `CLUSTER_ROLE_ARN=$(aws iam get-role --role-name LabEksClusterRole --query Role.Arn --output text) bash scripts/03-eks.sh` |
| El Ingress no crea el ALB | Faltan etiquetas en las subredes o el controlador no está listo | `kubectl -n kube-system logs deploy/aws-load-balancer-controller` y `kubectl -n cleanmarket describe ingress` |
| Pods en `ImagePullBackOff` | Imagen de otra arquitectura o sin salida por el NAT | Repite 06 (amd64) y revisa el NAT |
| HPA con `<unknown>` | metrics-server sin datos | Espera 2 min; `kubectl top pods -n cleanmarket` |
| Pods de un servicio en `Pending` | Topología DoNotSchedule con un solo nodo en una AZ | `kubectl get nodes -L topology.kubernetes.io/zone`; espera los 2 nodos |
| Aviso de concurrencia reservada en 09 | La cuota de la cuenta no permite reservar 5 | Documéntalo; el trigger igual queda limitado a 2 consumidores |
| `put-bucket-policy` rechazada | Block Public Access a nivel de cuenta | Avisa al docente; usa la URL HTTPS del objeto `index.html` |
| CloudShell sin espacio | Imágenes de Docker | `docker system prune -af` y repite 06 |
| La orden queda en `pendiente` | Trigger deshabilitado (lab pausado) o RDS detenida | `./up.sh resume`; revisa los logs de Process-Order y la DLQ |
