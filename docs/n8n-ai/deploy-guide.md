# n8n-ai - Guía de Despliegue
## n8n.example.com · CT220

La guía completa vive junto al stack, en [`stacks/n8n-ai/README.md`](../../stacks/n8n-ai/README.md),
para que se versione con el compose. Esta página resume la arquitectura y los comandos.

---

## Arquitectura

### Opción A (recomendada): Cloudflare Tunnel + Access

```
Navegador
    │  login de Cloudflare Access (mail con código, Google, GitHub…)
    ▼
Cloudflare (borde)  ── TLS, DNS y política de Access
    ▲
    │  túnel saliente: sin puertos abiertos en el host ni en el CT
    │
CT220 - n8n-ai LXC (192.168.2.220)
    └── Docker (/opt/n8n-ai)
          ├── cloudflared   → http://n8n:5678
          ├── n8n           → 127.0.0.1:5678 (solo dentro del CT)
          ├── n8n-runner    (Code node aislado)
          ├── litellm       (profile ai: gateway de modelos, sin puertos)
          └── postgres      (pgvector, volumen Docker en NVMe; bases n8n y litellm)
```

### Opción B: NPM

```
Internet
    │
    ▼
NPM CT200 (203.0.113.20)
    │  SSL termination (Let's Encrypt) + access list por IP
    │  n8n.example.com → 192.168.2.220:5678
    ▼
CT220 - n8n-ai LXC (192.168.2.220)
    └── Docker (/opt/n8n-ai): n8n · n8n-runner · postgres
```

En los dos casos los datos están en volúmenes Docker sobre el disco raíz (NVMe); no usa `hdd-pool`.

---

## Despliegue

### Opción A: Cloudflare Tunnel + Access

Requiere que el dominio tenga el DNS en Cloudflare. Usar un subdominio de primer nivel
(`n8n.example.com`): el certificado gratuito no cubre niveles más profundos.

1. **Networking → Tunnels → Create a tunnel** (Cloudflared). Copiar solo el token (`eyJ…`) y
   salir del asistente: no hace falta instalar `cloudflared` en el host. El túnel queda
   *Inactive* hasta el paso 2.
2. En el host Proxmox:

   ```bash
   install -m 600 /dev/null /root/n8n-tunnel.token && nano /root/n8n-tunnel.token
   infrastack containers n8n-ai -i 220 -n n8n --domain n8n.example.com \
     --tunnel-token-file /root/n8n-tunnel.token
   ```

   El túnel pasa a *Healthy*, pero todavía no publica nada: no tiene rutas.
3. **Access → Get started → Connect a private web application**: host interno `n8n`, `HTTP`,
   puerto `5678`, dominio + subdominio `n8n`, los mails del equipo y el túnel del paso 1.
   Crea juntos la ruta, el DNS y la política, así que el editor nunca queda sin login. Solo
   lista túneles ya conectados: por eso va después del despliegue.
4. En una ventana de incógnito, `https://n8n.example.com` tiene que mostrar primero la pantalla
   de Access y después el login de n8n.
5. Crear la cuenta owner siguiendo los pasos de *Cuenta owner* del
   [README del stack](../../stacks/n8n-ai/README.md#cuenta-owner): guardar el password antes de
   enviar el formulario, probar el login y recién después activar 2FA.

### Opción B: NPM

```bash
infrastack containers n8n-ai -i 220 -n n8n --domain n8n.example.com
```

Después: registro DNS hacia la IP pública de NPM, proxy host con Websockets y Let's Encrypt,
access list con las IPs del equipo y `location /metrics { deny all; return 404; }` en *Advanced*.
El resumen del script imprime los valores exactos.

---

## Después del despliegue

- Copiar `N8N_ENCRYPTION_KEY` de `/root/n8n-ai-credentials-ct220.txt` (host) a Vaultwarden.
- Si quedás afuera de n8n: `docker compose exec n8n n8n user-management:reset` y
  `docker compose restart n8n` (detalle en el README del stack).
- Verificar: `pct exec 220 -- bash -c 'cd /opt/n8n-ai && docker compose ps'`
  (y `docker compose logs cloudflared` en la opción A).
- Operación (actualizar, backups, exportar flujos) y el primer flujo de práctica:
  ver [`stacks/n8n-ai/README.md`](../../stacks/n8n-ai/README.md).

## IA: profile `ai` (LiteLLM)

n8n le habla a LiteLLM en `http://litellm:4000/v1` con una clave virtual con tope de gasto; la
clave real del proveedor (Cloudflare Workers AI) vive solo en LiteLLM. Requiere ~1 GB de RAM más
(`pct set 220 --memory 3072`). Dentro del CT:

```bash
cd /opt/n8n-ai
install -m 600 /dev/null /root/cf-ai.token && nano /root/cf-ai.token   # token "Workers AI: Read"
scripts/enable-ai.sh --litellm-version <versión de 14 días o más> \
  --cloudflare-account-id <ACCOUNT_ID> --cloudflare-token-file /root/cf-ai.token
shred -u /root/cf-ai.token
scripts/litellm-key.sh --alias n8n --budget 5   # se muestra una sola vez: guardarla
```

Detalle, equivalente sin scripts, prueba del gateway y el flujo con IA de ejemplo:
[README del stack](../../stacks/n8n-ai/README.md#profile-ai-litellm-como-gateway-de-modelos).

## Cambiar de opción

- **A → B**: primero `docker compose --profile tunnel stop cloudflared && docker compose --profile tunnel rm -f cloudflared`
  (con el profile desactivado, compose ya no lo gestiona); después, en `/opt/n8n-ai/.env`,
  `COMPOSE_PROFILES=` y `N8N_BIND_ADDR=0.0.0.0`; `docker compose up -d`; configurar NPM y el firewall.
- **B → A**: crear el túnel y la aplicación de Access; en `.env`, `COMPOSE_PROFILES=tunnel`,
  `N8N_BIND_ADDR=127.0.0.1` y `CLOUDFLARE_TUNNEL_TOKEN=<token>`; `docker compose up -d`;
  borrar el proxy host de NPM.
