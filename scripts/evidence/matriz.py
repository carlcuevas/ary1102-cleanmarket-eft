#!/usr/bin/env python3
"""Lee describe-security-groups (stdin) y escribe la matriz de trafico origen/destino/puerto en Markdown."""
import json, os, sys
names = {os.environ[k]: k.replace("SG_", "SG-") for k in ["SG_ALB", "SG_EKS", "SG_LAMBDA", "SG_RDS"] if os.environ.get(k)}
if os.environ.get("CLUSTER_SG"):
    names[os.environ["CLUSTER_SG"]] = "SG-cluster-EKS"
print("| Origen | Destino | Protocolo/puerto | Motivo |")
print("|---|---|---|---|")
for g in json.load(sys.stdin)["SecurityGroups"]:
    dst = names.get(g["GroupId"], g["GroupName"])
    if not g["IpPermissions"]:
        print(f"| (ninguno) | {dst} | sin reglas de entrada | Solo trafico saliente |")
    for p in g["IpPermissions"]:
        if p["IpProtocol"] == "-1":
            port = "todos"
        else:
            port = f"{p['IpProtocol'].upper()} {p['FromPort']}" + (f"-{p['ToPort']}" if p["ToPort"] != p["FromPort"] else "")
        for r in p.get("IpRanges", []):
            print(f"| {r['CidrIp']} | {dst} | {port} | {r.get('Description', '')} |")
        for u in p.get("UserIdGroupPairs", []):
            print(f"| {names.get(u['GroupId'], u['GroupId'])} | {dst} | {port} | {u.get('Description', '')} |")
