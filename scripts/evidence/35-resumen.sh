#!/usr/bin/env bash
# Junta los ultimos registros de evidencias/ en evidencias/RESUMEN.md (tablas listas para el informe).
source "$(dirname "$0")/../lib.sh"
python3 "$(dirname "$0")/resumen.py" todo "$ROOT_DIR/evidencias" | tee "$ROOT_DIR/evidencias/RESUMEN.md"
ok "evidencias/RESUMEN.md"
