#!/usr/bin/env python3
"""Genera docs/arquitectura-to-be.drawio con el estilo del diagrama de la defensa EP3 (iconos planos,
circulos numerados y etiquetas tipo pildora). Dos paginas del MISMO diagrama, con la misma numeracion:
  1) "Flujos"  : vista de la aplicacion (lo que se explica en 2 min)
  2) "Red"     : VPC /22, 6 subredes, Security Groups, rutas y Multi-AZ (lo que pide IE2.2.1 / IE2.3.1)
Iconos: Font Awesome Free (CC BY 4.0), incrustados como SVG. Fuente: Lato (Google Fonts)."""
import base64, os, re
from xml.sax.saxutils import escape

FA = os.environ.get('FA_DIR', 'node_modules/@fortawesome/fontawesome-free/svgs/solid')  # npm i @fortawesome/fontawesome-free@6
FONT = 'fontFamily=Lato;fontSource=https%3A%2F%2Ffonts.googleapis.com%2Fcss%3Ffamily%3DLato;'
INK, GREY = '#232F3E', '#5F6B7A'
C = dict(s3='#7AA116', api='#E7157B', alb='#8C4FFF', eks='#ED7100', lam='#ED7100', db='#C925D1', sqs='#E7157B',
         dlq='#5F7470', user='#232F3E', net='#8C4FFF', cw='#E7157B', ecr='#ED7100')
_icons = {}


def icon_uri(name, fill='#FFFFFF'):
    if (name, fill) not in _icons:
        svg = open(os.path.join(FA, name + '.svg')).read()
        svg = re.sub(r'<!--.*?-->', '', svg).replace('<path ', f'<path fill="{fill}" ')
        _icons[(name, fill)] = 'data:image/svg+xml,' + base64.b64encode(svg.encode()).decode()
    return _icons[(name, fill)]


class Page:
    def __init__(self, pid, name, w, h):
        self.pid, self.name, self.w, self.h = pid, name, w, h
        self.bg, self.edges, self.fg, self.n = [], [], [], 0

    def nid(self):
        self.n += 1
        return f'{self.pid}{self.n}'

    def cell(self, layer, value, style, x, y, w, h, cid=None):
        cid = cid or self.nid()
        layer.append(f'<mxCell id="{cid}" value="{escape(value, {chr(34): "&quot;"})}" style="{style}" vertex="1" parent="1">'
                     f'<mxGeometry x="{x}" y="{y}" width="{w}" height="{h}" as="geometry"/></mxCell>')
        return cid

    def box(self, value, style, x, y, w, h, cid=None):          # contenedores / zonas (al fondo)
        return self.cell(self.bg, value, style + FONT, x, y, w, h, cid)

    def text(self, value, x, y, w, h, size=12, color=GREY, extra=''):
        return self.cell(self.fg, value, f'text;html=1;whiteSpace=wrap;align=left;verticalAlign=middle;fontSize={size};fontColor={color};{FONT}{extra}', x, y, w, h)

    def icon(self, cid, fa, color, x, y, s, name, sub='', size=13, pos='bottom', radius=18):
        lab = f'<b>{name}</b>' + (f'<br><font color="{GREY}" style="font-size:{int(size*0.8)}px">{sub}</font>' if sub else '')
        if pos == 'bottom':
            lp = 'verticalLabelPosition=bottom;verticalAlign=top;align=center;spacingTop=2;'
        elif pos == 'right':
            lp = 'labelPosition=right;verticalLabelPosition=middle;align=left;verticalAlign=middle;spacingLeft=6;'
        elif pos == 'left':
            lp = 'labelPosition=left;verticalLabelPosition=middle;align=right;verticalAlign=middle;spacingRight=6;'
        else:
            lp = 'verticalLabelPosition=top;verticalAlign=bottom;align=center;spacingBottom=2;'
        self.cell(self.fg, lab, f'rounded=1;arcSize={radius};whiteSpace=nowrap;html=1;fillColor={color};strokeColor=none;fontSize={size};fontColor={INK};labelBackgroundColor=none;{lp}{FONT}', x, y, s, s, cid)
        p = s * 0.22
        self.cell(self.fg, '', f'shape=image;image={icon_uri(fa)};imageAspect=1;aspect=fixed;editable=0;movable=0;resizable=0;connectable=0;', x + p, y + p, s - 2 * p, s - 2 * p)
        return cid

    def num(self, n, x, y, d=32, size=15):
        return self.cell(self.fg, str(n), f'ellipse;html=1;fillColor={INK};strokeColor=#FFFFFF;strokeWidth=2;fontColor=#FFFFFF;fontStyle=1;fontSize={size};aspect=fixed;{FONT}', x, y, d, d)

    def pill(self, t, x, y, w, h=26, size=13, color=INK):
        return self.cell(self.fg, t, f'rounded=1;arcSize=50;html=1;whiteSpace=wrap;fillColor=#FFFFFF;strokeColor=#D5DBDB;fontStyle=2;fontSize={size};fontColor={color};{FONT}', x, y, w, h)

    def edge(self, s, t, pts=(), ex=None, en=None, style='', value='', sp=None):
        st = f'html=1;rounded=0;endArrow=block;endFill=1;endSize=5;strokeColor={INK};strokeWidth=2.5;fontSize=12;labelBackgroundColor=none;{FONT}' + style
        if ex: st += f'exitX={ex[0]};exitY={ex[1]};exitDx=0;exitDy=0;'
        if en: st += f'entryX={en[0]};entryY={en[1]};entryDx=0;entryDy=0;'
        g = '<mxGeometry relative="1" as="geometry">' + (f'<mxPoint x="{sp[0]}" y="{sp[1]}" as="sourcePoint"/>' if sp else '')
        if pts: g += '<Array as="points">' + ''.join(f'<mxPoint x="{a}" y="{b}"/>' for a, b in pts) + '</Array>'
        g += '</mxGeometry>'
        self.edges.append(f'<mxCell id="{self.nid()}" value="{escape(value, {chr(34): "&quot;"})}" style="{st}" edge="1" parent="1" ' + (f'source="{s}" ' if s else '') + f'target="{t}">{g}</mxCell>')

    def xml(self):
        return (f'<diagram id="{self.pid}" name="{self.name}"><mxGraphModel dx="{self.w}" dy="{self.h}" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="1" pageScale="1" pageWidth="{self.w}" pageHeight="{self.h}" background="#FFFFFF" math="0" shadow="0">'
                f'<root><mxCell id="0"/><mxCell id="1" parent="0"/>{"".join(self.bg + self.edges + self.fg)}</root></mxGraphModel></diagram>')


ASYNC = 'dashed=1;dashPattern=6 4;strokeColor=#ED7100;'

# =====================================================================================
# Pagina 1 - Flujos (misma composicion que la diagramacion de la defensa EP3)
# =====================================================================================
P = Page('f', '1 · Flujos de la aplicación', 1960, 900)
P.text('<b>CleanMarket Fintech SpA · Arquitectura TO-BE híbrida</b> &nbsp;<font color="#5F6B7A">EKS (CRUD de productos) + serverless (carrito y órdenes)</font>', 40, 8, 1300, 30, 20, INK)
P.icon('cli', 'user', C['user'], 45, 60, 104, 'Cliente', size=24, radius=16)
P.icon('s3', 'box-open', C['s3'], 45, 330, 104, 'S3', 'sitio estático', 24, radius=16)
P.icon('api', 'plug', C['api'], 262, 372, 120, 'API Gateway', 'REST · prod', 24, radius=16)
P.icon('alb', 'sitemap', C['alb'], 765, 160, 92, 'ALB', 'listener 80', 22, radius=16)
P.box('', f'rounded=1;arcSize=6;fillColor=#FEF4E8;strokeColor={C["eks"]};dashed=1;dashPattern=8 6;strokeWidth=2.5;', 905, 50, 650, 280)
P.cell(P.fg, '', f'shape=image;image={icon_uri("cubes", "#ED7100")};imageAspect=1;aspect=fixed;connectable=0;', 928, 70, 34, 34)
P.text('<b>Amazon EKS · CRUD de productos</b>', 970, 70, 520, 34, 22, C['eks'])
for i, (m, port) in enumerate([('GET', 3001), ('POST', 3002), ('PUT', 3003), ('DELETE', 3004)]):
    P.icon(f'pod{i}', 'cube', C['eks'], 982 + i * 135, 150, 86, m, f':{port}', 20, radius=16)
P.text('<i>4 Deployments × 2 réplicas en 2 AZ · HPA 2–5 (CPU 70 %) · imágenes en ECR</i>', 930, 292, 600, 26, 14, '#B35400', 'align=center;')
P.icon('rds', 'database', C['db'], 1750, 362, 140, 'RDS MySQL', 'Multi-AZ · privada', 24, radius=16)
P.icon('cart', 'bolt', C['lam'], 748, 392, 92, 'Lambda Cart', size=22, radius=16)
P.icon('ddb', 'database', C['db'], 1122, 392, 92, 'DynamoDB', 'TTL 24 h · estados', 22, radius=16)
P.icon('co', 'bolt', C['lam'], 748, 652, 92, 'Create-Order', 'POST → 202 · GET estado', 22, radius=16); P.num(11, 882, 800, 30, 14)
P.icon('sqs', 'right-left', C['sqs'], 1122, 652, 92, 'SQS', 'visibilidad 360 s', 22, radius=16)
P.icon('dlq', 'triangle-exclamation', C['dlq'], 1140, 570, 56, 'DLQ', '3 reintentos', 20, pos='right', radius=14)
P.icon('po', 'bolt', C['lam'], 1425, 652, 92, 'Process-Order', 'idempotente · en la VPC', 22, radius=16)
# flujos
P.edge(None, 's3', en=(0.5, 0), sp=(97, 202)); P.num(1, 81, 228, 32); P.text('<i>HTML/JS</i>', 125, 232, 100, 26, 18)
P.edge('cli', 'api', [(322, 112)], ex=(1, 0.5), en=(0.5, 0)); P.pill('HTTPS', 196, 76, 90, 30, 17); P.num(2, 306, 236, 32)
P.edge('api', 'alb', [(469, 432), (469, 206)], ex=(1, 0.5), en=(0, 0.5)); P.pill('/api/products', 505, 160, 200, 32, 18); P.num(3, 451, 188, 36, 17)
P.edge('api', 'cart', ex=(1, 0.5), en=(0, 0.43)); P.pill('/api/cart', 530, 386, 150, 32, 18); P.num(4, 451, 414, 36, 17)
P.edge('api', 'co', [(469, 432), (469, 698)], ex=(1, 0.5), en=(0, 0.5)); P.pill('/api/orders', 516, 652, 170, 32, 18); P.num(5, 451, 680, 36, 17)
for i in range(4):
    P.edge('alb', f'pod{i}', [(811, 124), (1025 + i * 135, 124)], ex=(0.5, 0), en=(0.5, 0))
P.edge('cart', 'ddb', ex=(1, 0.5), en=(0, 0.5)); P.pill('guarda / lee', 880, 386, 175, 32, 18)
P.edge('co', 'ddb', [(794, 580), (1078, 580), (1078, 470)], ex=(0.5, 0), en=(0, 0.85)); P.pill('lee carrito · pendiente', 812, 562, 240, 32, 18); P.num(6, 1060, 520, 36, 17)
P.edge('co', 'sqs', ex=(1, 0.5), en=(0, 0.5)); P.pill('publica y responde 202', 848, 652, 250, 32, 18); P.num(7, 962, 714, 36, 17)
P.edge('sqs', 'dlq', ex=(0.5, 0), en=(0.5, 1), style=ASYNC + 'strokeColor=#5F7470;strokeWidth=2;')
P.edge('sqs', 'po', ex=(1, 0.5), en=(0, 0.5), style=ASYNC); P.pill('consume · lote 1 · máx. 2', 1222, 652, 195, 32, 16); P.num(8, 1302, 714, 36, 17)
P.edge('po', 'rds', [(1696, 698), (1696, 452)], ex=(1, 0.5), en=(0, 0.64), style=ASYNC); P.pill('INSERT · order_id UNIQUE', 1528, 652, 160, 50, 15); P.num(9, 1678, 545, 36, 17)
P.edge('po', 'ddb', [(1471, 438)], ex=(0.5, 0), en=(1, 0.5), style=ASYNC); P.pill('marca procesado', 1235, 390, 185, 32, 18); P.num(10, 1453, 525, 36, 17)
P.edge('pod3', 'rds', [(1650, 193), (1650, 400)], ex=(1, 0.5), en=(0, 0.27)); P.pill('SQL :3306', 1565, 150, 110, 32, 17)
P.box('', 'rounded=1;arcSize=8;fillColor=#F8F9FA;strokeColor=#D5DBDB;', 30, 610, 400, 275)
P.text('<b>Cómo leerlo</b><br><b>1–2</b> El sitio (S3) llama a API Gateway por HTTPS.<br><b>3</b> Productos: ALB → pod según método (GET/POST/PUT/DELETE) → RDS.'
       '<br><b>4</b> Carrito: Lambda Cart ↔ DynamoDB (TTL 24 h).<br><b>5–7</b> Create-Order lee el carrito, guarda la orden <i>pendiente</i>, la publica en SQS y responde 202.'
       '<br><b>8–10</b> Process-Order consume la cola, inserta en RDS sin duplicar y marca <i>procesado</i>.<br><b>11</b> El sitio consulta GET /api/orders/{id}: solo con <i>procesado</i> muestra «Su pedido fue procesado».'
       '<br><font color="#ED7100">- - -</font> asíncrono (SQS) &nbsp;&nbsp; —— síncrono', 42, 616, 380, 265, 13, INK, 'verticalAlign=top;')

# =====================================================================================
# Pagina 2 - Red (VPC, subredes, SG, rutas, Multi-AZ) con la misma numeracion
# =====================================================================================
R = Page('r', '2 · Red, seguridad y alta disponibilidad', 1920, 1240)
B = 'html=1;whiteSpace=wrap;verticalAlign=top;align=left;spacingLeft=12;spacingTop=6;fontStyle=1;'
SG = f'rounded=1;arcSize=6;fillColor=none;strokeColor=#DD3522;strokeWidth=1.5;dashed=1;dashPattern=6 4;html=1;whiteSpace=wrap;verticalAlign=top;align=left;spacingLeft=6;fontColor=#DD3522;fontSize=11;fontStyle=1;{FONT}'


def lbl(n, t):
    return (f'<span style="background:{INK};color:#fff;border-radius:10px;padding:0 6px;font-weight:bold;font-style:normal">{n}</span> '
            f'<span style="background:#fff;border:1px solid #D5DBDB;border-radius:10px;padding:1px 7px;font-style:italic">{t}</span>') if n else \
           f'<span style="background:#fff;border:1px solid #D5DBDB;border-radius:10px;padding:1px 7px;font-style:italic">{t}</span>'


R.text('<b>CleanMarket · Red, seguridad y alta disponibilidad</b> &nbsp;<font color="#5F6B7A">región us-east-1 · los números coinciden con la vista de flujos</font>', 30, 8, 1400, 30, 20, INK)
R.box('Servicios administrados regionales · fuera de la VPC (multi-AZ por diseño de AWS)', B + 'rounded=1;arcSize=4;fillColor=#F8F9FA;strokeColor=#D5DBDB;fontSize=12;fontColor=#5F6B7A;fontStyle=2;', 150, 50, 1420, 235)
R.icon('cli', 'user', C['user'], 40, 120, 60, 'Cliente', size=13)
R.icon('s3', 's3' and 'box-open', C['s3'], 200, 110, 60, 'S3', 'sitio estático')
R.icon('api', 'plug', C['api'], 370, 110, 60, 'API Gateway', 'REST · prod', pos='top')
R.icon('cart', 'bolt', C['lam'], 545, 110, 60, 'Lambda Cart')
R.icon('co', 'bolt', C['lam'], 705, 110, 60, 'Create-Order')
R.icon('sqs', 'right-left', C['sqs'], 960, 110, 60, 'SQS', 'cleanmarket-ordenes')
R.icon('dlq', 'triangle-exclamation', C['dlq'], 1085, 118, 44, 'DLQ', '3 reintentos')
R.icon('ddb', 'database', C['db'], 1210, 110, 60, 'DynamoDB', 'cleanmarket-carrito')
R.icon('ecr', 'boxes-stacked', C['ecr'], 1340, 110, 60, 'ECR', '4 repositorios')
R.icon('cw', 'chart-line', C['cw'], 1470, 110, 60, 'CloudWatch', 'dashboard · alarmas')

R.box('VPC cleanmarket-vpc · 10.36.0.0/22', B + f'rounded=1;arcSize=1;fillColor=#FBF9FF;strokeColor={C["net"]};strokeWidth=2;fontSize=15;fontColor={C["net"]};', 150, 320, 1420, 880)
R.box('Availability Zone us-east-1a', B + 'rounded=1;arcSize=1;fillColor=none;strokeColor=#147EBA;dashed=1;fontSize=13;fontColor=#147EBA;align=center;spacingLeft=0;', 170, 360, 650, 825)
R.box('Availability Zone us-east-1b', B + 'rounded=1;arcSize=1;fillColor=none;strokeColor=#147EBA;dashed=1;fontSize=13;fontColor=#147EBA;align=center;spacingLeft=0;', 900, 360, 650, 825)
PUB = B + 'rounded=1;arcSize=3;fillColor=#EEF6E3;strokeColor=#7AA116;fontSize=12;fontColor=#3B6E0F;'
APP = B + 'rounded=1;arcSize=2;fillColor=#E8F3FB;strokeColor=#3C8DCB;fontSize=12;fontColor=#1F5F8B;'
DAT = B + 'rounded=1;arcSize=3;fillColor=#F8ECFA;strokeColor=#C925D1;fontSize=12;fontColor=#8A1C8F;'
R.box('Pública · cleanmarket-pub-a · 10.36.0.0/25', PUB, 185, 395, 620, 150)
R.box('Pública · cleanmarket-pub-b · 10.36.0.128/25', PUB, 915, 395, 620, 150)
R.box('Privada APP · cleanmarket-app-a · 10.36.1.0/25', APP, 185, 565, 620, 390)
R.box('Privada APP · cleanmarket-app-b · 10.36.1.128/25', APP, 915, 565, 620, 390)
R.box('Privada DATA · cleanmarket-data-a · 10.36.2.0/25', DAT, 185, 975, 620, 195)
R.box('Privada DATA · cleanmarket-data-b · 10.36.2.128/25', DAT, 915, 975, 620, 195)

R.icon('igw', 'globe', C['net'], 845, 296, 50, 'Internet Gateway', pos='left', size=12, radius=14)
R.icon('vpce', 'link', C['net'], 1495, 296, 50, 'VPC Endpoint<br>Gateway DynamoDB', pos='left', size=12, radius=14)
R.icon('nat', 'shuffle', C['net'], 230, 440, 52, 'NAT Gateway', 'único · punto único de falla', pos='right', size=12, radius=14)
R.cell(R.bg, 'SG-ALB · TCP 80 ← 0.0.0.0/0', SG + 'verticalAlign=bottom;spacingBottom=2;', 780, 412, 180, 146)
R.icon('alb', 'sitemap', C['alb'], 842, 430, 56, 'ALB', 'listener 80 · por método', size=12, radius=14)

for az, x0 in (('a', 200), ('b', 930)):
    R.cell(R.bg, 'SG-EKS · TCP 3001–3004 ← SG-ALB · interno', SG, x0 - 5, 598, 420, 335)
    R.box('', f'rounded=1;arcSize=3;fillColor=#FFFFFF;strokeColor={C["eks"]};strokeWidth=1.5;', x0 + 5, 625, 400, 300, f'node{az}')
    R.cell(R.fg, '', f'shape=image;image={icon_uri("server", "#ED7100")};imageAspect=1;aspect=fixed;connectable=0;', x0 + 14, 632, 20, 20)
    R.text('<b>Nodo EKS t3.medium</b> · Node Group cleanmarket-ng (2–4) · EBS cifrado', x0 + 40, 630, 360, 22, 11, INK)
    for i, (svc, port, m) in enumerate([('get-products', 3001, 'GET'), ('create-product', 3002, 'POST'), ('update-product', 3003, 'PUT'), ('delete-product', 3004, 'DELETE')]):
        px, py = x0 + 22 + (i % 2) * 190, 668 + (i // 2) * 82
        R.icon(f'pod{az}{i}', 'cube', C['eks'], px, py, 46, svc, f'{m} :{port}', pos='right', size=11, radius=12)
    R.text('2 réplicas por servicio repartidas en 2 AZ · HPA 2–5 · CPU 70 %<br>readiness /health · preStop 15 s · imágenes desde ECR', x0 + 20, 840, 380, 40, 11, '#B35400', 'align=center;')
R.cell(R.bg, 'SG-Lambda · sin entrada', SG, 640, 960 - 300, 150, 120)
R.icon('eni', 'bolt', C['lam'], 692, 700, 44, 'ENI', 'Process-Order', size=11, radius=12)
R.cell(R.bg, 'SG-Lambda · sin entrada', SG, 1370, 660, 170, 150)
R.icon('po', 'bolt', C['lam'], 1470, 700, 56, 'Process-Order', 'ENI en app-a/b', pos='left', size=12, radius=14)
R.cell(R.bg, 'SG-RDS · TCP 3306 ← SG-EKS, SG-Lambda', SG, 335, 1003, 230, 150)
R.icon('rdsa', 'database', C['db'], 422, 1035, 58, 'RDS standby', 'réplica síncrona', size=12, radius=14)
R.cell(R.bg, 'SG-RDS · TCP 3306 ← SG-EKS, SG-Lambda', SG, 1065, 1003, 230, 150)
R.icon('rdsb', 'database', C['db'], 1152, 1035, 58, 'RDS MySQL primaria', 'cleanmarket-rds · cifrada', size=12, radius=14)
R.text('<b>rt-public</b>: 0.0.0.0/0 → IGW', 1330, 515, 200, 22, 11)
R.text('<b>rt-app</b>: 0.0.0.0/0 → NAT · DynamoDB → VPC Endpoint', 930, 930, 360, 22, 11)
R.text('<b>rt-data</b>: solo local · sin ruta a Internet', 1300, 1143, 230, 22, 11)

R.edge('cli', 's3', ex=(1, 0.5), en=(0, 0.5), value=lbl(1, 'HTML/JS'))
R.edge('cli', 'api', [(70, 232), (335, 232), (335, 152)], ex=(0.5, 1), en=(0, 0.7), value=lbl(2, 'HTTPS'))
R.edge('api', 'cart', ex=(1, 0.5), en=(0, 0.5), value=lbl(4, '/api/cart'))
R.edge('cart', 'ddb', [(575, 80), (1225, 80)], ex=(0.5, 0), en=(0.25, 0), value=lbl(0, 'guarda / lee'))
R.edge('co', 'ddb', [(735, 94), (1255, 94)], ex=(0.5, 0), en=(0.75, 0), value=lbl(6, 'lee carrito · pendiente'))
R.edge('api', 'co', [(415, 252), (680, 252), (680, 140)], ex=(0.75, 1), en=(0, 0.5), value=lbl(5, '/api/orders'))
R.edge('co', 'sqs', ex=(1, 0.5), en=(0, 0.5), style=ASYNC, value=lbl(7, 'publica'))
R.edge('sqs', 'dlq', ex=(1, 0.5), en=(0, 0.5), style=ASYNC + 'strokeColor=#5F7470;strokeWidth=2;')
R.edge('api', 'igw', [(388, 270), (870, 270)], ex=(0.3, 1), en=(0.5, 0), value=lbl(3, '/api/products · HTTP 80'))
R.edge('igw', 'alb', ex=(0.5, 1), en=(0.5, 0))
R.edge('alb', 'nodea', [(760, 458), (760, 520), (505, 520)], ex=(0, 0.5), en=(0.75, 0))
R.edge('alb', 'nodeb', [(1305, 458)], ex=(1, 0.5), en=(0.94, 0), value=lbl(0, 'GET→3001 · POST→3002 · PUT→3003 · DELETE→3004'))
R.edge('nodea', 'rdsb', [(405, 960), (1166, 960)], ex=(0.5, 1), en=(0.25, 0), value=lbl(0, 'SQL :3306'))
R.edge('nodeb', 'rdsb', ex=(0.6, 1), en=(0.65, 0))
R.edge('sqs', 'po', [(990, 290), (1498, 290)], ex=(0.5, 1), en=(0.5, 0), style=ASYNC, value=lbl(8, 'lote 1 · máx. 2'))
R.edge('po', 'rdsb', [(1498, 1064)], ex=(0.5, 1), en=(1, 0.5), style=ASYNC, value=lbl(9, 'INSERT · order_id UNIQUE'))
R.edge('po', 'vpce', [(1552, 728), (1552, 321)], ex=(1, 0.5), en=(1, 0.5), style=ASYNC)
R.edge('vpce', 'ddb', [(1520, 260), (1300, 260), (1300, 140)], ex=(0.5, 0), en=(1, 0.5), style=ASYNC, value=lbl(10, 'marca procesado'))
R.edge('rdsb', 'rdsa', ex=(0, 0.5), en=(1, 0.5), style='startArrow=block;startFill=1;strokeColor=#C925D1;strokeWidth=2;', value=lbl(0, 'replicación síncrona · failover automático'))
R.box('', 'rounded=1;arcSize=4;fillColor=#FFFFFF;strokeColor=#D5DBDB;', 1595, 50, 300, 1150)
R.text('<b>Leyenda</b><br>—— síncrono (petición/respuesta)<br><font color="#ED7100">- - -</font> asíncrono (SQS)<br><font color="#879196">· · ·</font> salida a Internet (NAT)'
       '<br><font color="#DD3522">[- -]</font> Security Group: regla de entrada<br><br><b>Matriz de tráfico</b><br>Internet → SG-ALB : TCP 80<br>SG-ALB → SG-EKS : TCP 3001–3004'
       '<br>SG-EKS → SG-RDS : TCP 3306<br>SG-Lambda → SG-RDS : TCP 3306<br>SG-Lambda : sin reglas de entrada<br>Process-Order → DynamoDB : VPC Endpoint'
       '<br><br><b>Alta disponibilidad</b><br>• ALB y nodos en 2 AZ<br>• 2 réplicas por servicio (topología por zona)<br>• RDS Multi-AZ con failover automático<br>• Lambda, SQS, DynamoDB y S3: multi-AZ administrado'
       '<br><br><b>Límites del laboratorio</b><br>• 1 NAT en 1a: punto único de falla<br>• LabRole compartido (no se crean roles)<br>• API sin autenticación: userId = sesión<br>• HTTP en ALB y sitio (propuesta: CloudFront + ACM)'
       '<br><br><font color="#5F6B7A">Iconos: Font Awesome Free (CC BY 4.0)</font>', 1610, 60, 275, 1120, 13, INK, 'verticalAlign=top;')

out = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'arquitectura-to-be.drawio')
open(out, 'w', encoding='utf-8').write('<mxfile host="app.diagrams.net">' + P.xml() + R.xml() + '</mxfile>')
print(out)
