# Resumen de evidencias CleanMarket EFT

### Prueba end-to-end (2026-12-08 22:18:11)

- Sesion `et-test-3ada80595d2a`, orden `ORD-f9497504-e079-4a0d-90f1-b43f8fcdb24b`, total 5980, filas RDS: 1

| # | Metodo | Ruta | HTTP |
|---|---|---|---|
| 1 | GET | `/api/products` | 200 |
| 2 | POST | `/api/products` | 201 |
| 3 | PUT | `/api/products/8` | 200 |
| 4 | GET | `/api/products/8` | 200 |
| 5 | POST | `/api/products` | 201 |
| 6 | POST | `/api/cart` | 200 |
| 7 | POST | `/api/cart` | 200 |
| 8 | GET | `/api/cart?userId=et-test-3ada80595d2a` | 200 |
| 9 | GET | `/api/cart?userId=et-test-3ada80595d2a-other` | 200 |
| 10 | DELETE | `/api/cart/9?userId=et-test-3ada80595d2a` | 200 |
| 11 | GET | `/api/cart?userId=et-test-3ada80595d2a` | 200 |
| 12 | POST | `/api/orders` | 202 |
| 13 | GET | `/api/orders/ORD-f9497504-e079-4a0d-90f1-b43f8fcdb24b?userId=et-test-3ada80595d2a` | 200 |
| 14 | GET | `/api/orders/ORD-f9497504-e079-4a0d-90f1-b43f8fcdb24b?userId=et-test-3ada80595d2a` | 200 |
| 15 | GET | `/api/cart?userId=et-test-3ada80595d2a` | 200 |
| 16 | GET | `/api/orders/ORD-f9497504-e079-4a0d-90f1-b43f8fcdb24b?userId=et-test-3ada80595d2a-other` | 404 |
| 17 | DELETE | `/api/products/8` | 200 |
| 18 | DELETE | `/api/products/9` | 200 |

### Registro HPA get-products (2026-12-08 19:18:16, UTC-3)

- Objetivo: https://a919guhcib.execute-api.us-east-1.amazonaws.com/prod/api/products  
- Duracion total: 202.86 s; carga detenida en t=97.65 s  
- Solicitudes: 22790 OK / 2 con error; latencia media 191.2 ms, p95 397.57 ms  
- CPU maxima 248 % del request (objetivo 70 %); replicas: 2 -> 5 -> 2  
- Aumento observado: True; retorno al nivel inicial: True

| Fase | Hora | t (s) | CPU % | HPA deseadas | Disponibles | HTTP OK | HTTP error |
|---|---|---|---|---|---|---|---|
| antes | 19:18:20 | 4 | 1 | 2 | 2 | 0 | 0 |
| durante | 19:18:45 | 29 | 18 | 2 | 2 | 5176 | 2 |
| durante | 19:19:16 | 60 | 248 | 5 | 5 | 7451 | 0 |
| durante | 19:19:54 | 98 | 190 | 5 | 5 | 10115 | 0 |
| despues | 19:20:12 | 115 | 136 | 5 | 5 | 48 | 0 |
| despues | 19:20:29 | 133 | 66 | 5 | 5 | 0 | 0 |
| despues | 19:20:47 | 150 | 16 | 5 | 5 | 0 | 0 |
| despues | 19:21:04 | 168 | 1 | 5 | 5 | 0 | 0 |
| despues | 19:21:22 | 185 | 1 | 5 | 5 | 0 | 0 |
| despues | 19:21:39 | 203 | 1 | 2 | 2 | 0 | 0 |

### Recuperacion de un pod (2026-12-08 19:21:42, UTC-3)

- Pod eliminado: `get-products-6565b68b7d-9q4st` UID `c65e874f-fa81-4091-af5c-fb79ec71a01a` en nodo `ip-10-36-1-187.ec2.internal` (t=5.49 s)  
- Reemplazo Ready: UID `b19e3ad3-2ed1-4348-9871-ac3bc06b0dea` en **17.17 s**  
- Consultas HTTP durante la prueba: 102 OK / 0 con error (errores observados: 0)  
- Latencia media 23.81 ms, p95 36.99 ms  
- Resultado: OK

| Hora | t (s) | Deseadas | Disponibles | Pods Ready (nombre) | HTTP OK acum. | HTTP error acum. |
|---|---|---|---|---|---|---|
| 19:21:45 | 2.48 | 2 | 2 | 9q4st, kj45p | 0 | 0 |
| 19:21:51 | 9.19 | 2 | 1 | kj45p | 25 | 0 |
| 19:21:56 | 13.65 | 2 | 1 | kj45p | 41 | 0 |
| 19:22:00 | 18.18 | 2 | 1 | kj45p | 58 | 0 |
| 19:22:05 | 22.66 | 2 | 2 | kj45p, rx5bv | 74 | 0 |
| 19:22:12 | 30.27 | 2 | 2 | kj45p, rx5bv | 102 | 0 |

### Idempotencia de ordenes (idempotencia-20261208T222214Z.json)

| orderId | messageId del reenvio | Filas RDS antes | Filas RDS despues | Total | Logs con el messageId | Resultado |
|---|---|---|---|---|---|---|
| `ORD-897a888c-b03c-4be8-a55e-e6b857c8ab41` | `6b9c57e7-e67a-49c8-977a-38c47bd4c5d4` | 1 | 1 | 3990.00 | 1 | OK |

### Matriz de trafico (Security Groups reales)

| Origen | Destino | Protocolo/puerto | Motivo |
|---|---|---|---|
| 0.0.0.0/0 | SG-ALB | TCP 80 | API-Gateway-y-clientes-HTTP |
| (ninguno) | SG-LAMBDA | sin reglas de entrada | Solo trafico saliente |
| SG-EKS | SG-RDS | TCP 3306 | pods-EKS-a-MySQL |
| SG-LAMBDA | SG-RDS | TCP 3306 | Process-Order-a-MySQL |
| SG-EKS | SG-EKS | todos | trafico-interno-del-cluster |
| SG-ALB | SG-EKS | TCP 3001-3004 | ALB-a-pods |

