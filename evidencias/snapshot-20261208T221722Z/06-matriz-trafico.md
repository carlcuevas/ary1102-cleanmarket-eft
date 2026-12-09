| Origen | Destino | Protocolo/puerto | Motivo |
|---|---|---|---|
| 0.0.0.0/0 | SG-ALB | TCP 80 | API-Gateway-y-clientes-HTTP |
| (ninguno) | SG-LAMBDA | sin reglas de entrada | Solo trafico saliente |
| SG-EKS | SG-RDS | TCP 3306 | pods-EKS-a-MySQL |
| SG-LAMBDA | SG-RDS | TCP 3306 | Process-Order-a-MySQL |
| SG-EKS | SG-EKS | todos | trafico-interno-del-cluster |
| SG-ALB | SG-EKS | TCP 3001-3004 | ALB-a-pods |
