#!/usr/bin/env python3
"""Convierte los JSON de evidencias (HPA, recuperacion, idempotencia, e2e) en tablas Markdown y CSV para el informe.
Uso: resumen.py hpa|recuperacion|idempotencia|e2e <archivo.json>   |   resumen.py todo <carpeta evidencias>"""
import csv, datetime, glob, json, os, sys

TZ = datetime.timezone(datetime.timedelta(hours=-3))  # Chile continental (verano, UTC-3)


def local(utc):
    try:
        return datetime.datetime.fromisoformat(utc).astimezone(TZ).strftime('%Y-%m-%d %H:%M:%S')
    except Exception:
        return utc or '-'


def cpu(row):
    for m in (row.get('hpa') or {}).get('currentMetrics') or []:
        cur = (m.get('resource') or {}).get('current') or {}
        if 'averageUtilization' in cur:
            return cur['averageUtilization']
    return None


def hpa(path):
    d = json.load(open(path))
    s = d.get('samples', [])
    if not s:
        return f'Sin muestras en {path}\n'
    stop = d.get('load_stopped_t', float('inf'))
    rows, prev_ok, prev_fail = [], 0, 0
    for i, r in enumerate(s):
        fase = 'antes' if i == 0 else ('durante' if r['t'] <= stop else 'despues')
        ok_d, fail_d = r['ok'] - prev_ok, r['failed'] - prev_fail
        prev_ok, prev_fail = r['ok'], r['failed']
        rows.append([fase, local(r['utc']), round(r['t']), cpu(r), (r.get('hpa') or {}).get('desiredReplicas', r['desired']), r['desired'], r['available'], ok_d, fail_d])
    with open(os.path.splitext(path)[0] + '.csv', 'w', newline='') as f:
        w = csv.writer(f)
        w.writerow(['fase', 'hora_local', 't_s', 'cpu_pct_vs_request', 'hpa_deseadas', 'deploy_deseadas', 'disponibles', 'http_ok_intervalo', 'http_error_intervalo'])
        w.writerows(rows)
    cpus = [r[3] for r in rows if r[3] is not None]
    out = [f"### Registro HPA get-products ({local(d.get('start_utc'))}, UTC-3)", '',
           f"- Objetivo: {d.get('target')}  ",
           f"- Duracion total: {d.get('elapsed_seconds')} s; carga detenida en t={d.get('load_stopped_t', '-')} s  ",
           f"- Solicitudes: {d.get('requests', {}).get('ok', 0)} OK / {d.get('requests', {}).get('failed', 0)} con error; latencia media {d.get('latency_ms', {}).get('mean', '-')} ms, p95 {d.get('latency_ms', {}).get('p95', '-')} ms  ",
           f"- CPU maxima {max(cpus) if cpus else '-'} % del request (objetivo 70 %); replicas: {rows[0][6]} -> {max(r[6] for r in rows)} -> {rows[-1][6]}  ",
           f"- Aumento observado: {d.get('scale_out_observed')}; retorno al nivel inicial: {d.get('scale_down_observed', False)}", '',
           '| Fase | Hora | t (s) | CPU % | HPA deseadas | Disponibles | HTTP OK | HTTP error |', '|---|---|---|---|---|---|---|---|']
    out += [f'| {r[0]} | {r[1][11:]} | {r[2]} | {r[3] if r[3] is not None else "-"} | {r[4]} | {r[6]} | {r[7]} | {r[8]} |' for r in rows]
    return '\n'.join(out) + '\n'


def recuperacion(path):
    d = json.load(open(path))
    s = d.get('samples', [])
    victim = d.get('deleted_pod', {})
    out = [f"### Recuperacion de un pod ({local(d.get('start_utc'))}, UTC-3)", '',
           f"- Pod eliminado: `{victim.get('name')}` UID `{victim.get('uid')}` en nodo `{victim.get('node')}` (t={d.get('delete_t')} s)  ",
           f"- Reemplazo Ready: UID `{', '.join(d.get('replacement_uids', []))}` en **{d.get('recovery_seconds')} s**  ",
           f"- Consultas HTTP durante la prueba: {d.get('requests', {}).get('ok')} OK / {d.get('requests', {}).get('failed')} con error (errores observados: {d.get('http_errors_observed')})  ",
           f"- Latencia media {d.get('latency_ms', {}).get('mean', '-')} ms, p95 {d.get('latency_ms', {}).get('p95', '-')} ms  ",
           f"- Resultado: {'OK' if d.get('success') else 'NO acreditado'}", '',
           '| Hora | t (s) | Deseadas | Disponibles | Pods Ready (nombre) | HTTP OK acum. | HTTP error acum. |', '|---|---|---|---|---|---|---|']
    for r in s:
        out.append(f"| {local(r['utc'])[11:]} | {r['t']} | {r['desired']} | {r['available']} | {', '.join(p['name'].split('-')[-1] for p in r['pods'])} | {r['ok']} | {r['failed']} |")
    return '\n'.join(out) + '\n'


def idempotencia(path):
    d = json.load(open(path))
    return '\n'.join([f"### Idempotencia de ordenes ({os.path.basename(path)})", '',
                      '| orderId | messageId del reenvio | Filas RDS antes | Filas RDS despues | Total | Logs con el messageId | Resultado |', '|---|---|---|---|---|---|---|',
                      f"| `{d.get('orderId')}` | `{d.get('messageId')}` | {d.get('rows_before')} | {d.get('rows_after')} | {d.get('total')} | {d.get('processor_log_matches')} | {'OK' if d.get('success') else 'FALLA'} |"]) + '\n'


def e2e(path):
    d = json.load(open(path))
    out = [f"### Prueba end-to-end ({d.get('fecha_local', os.path.basename(path))})", '',
           f"- Sesion `{d.get('userId')}`, orden `{d.get('orderId')}`, total {d.get('orderTotal')}, filas RDS: {len(d.get('rds_rows', []))}", '',
           '| # | Metodo | Ruta | HTTP |', '|---|---|---|---|']
    out += [f"| {i} | {c['method']} | `{c['route']}` | {c['status']} |" for i, c in enumerate(d.get('checks', []), 1)]
    return '\n'.join(out) + '\n'


def latest(folder, pattern):
    files = sorted(f for f in glob.glob(os.path.join(folder, pattern)) if not f.endswith('.event.json'))
    return files[-1] if files else None


if __name__ == '__main__':
    mode, arg = sys.argv[1], sys.argv[2]
    fn = {'hpa': hpa, 'recuperacion': recuperacion, 'idempotencia': idempotencia, 'e2e': e2e}
    if mode in fn:
        print(fn[mode](arg))
    else:
        print('# Resumen de evidencias CleanMarket EFT\n')
        for m, pat in [('e2e', 'e2e-*.json'), ('hpa', 'hpa-*.json'), ('recuperacion', 'recuperacion-*.json'), ('idempotencia', 'idempotencia-*.json')]:
            f = latest(arg, pat)
            print(fn[m](f) if f else f'### {m}: sin registro aun\n')
        snap = sorted(glob.glob(os.path.join(arg, 'snapshot-*', '06-matriz-trafico.md')))
        if snap:
            print('### Matriz de trafico (Security Groups reales)\n\n' + open(snap[-1]).read())
