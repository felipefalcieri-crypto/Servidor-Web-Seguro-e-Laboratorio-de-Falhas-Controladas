# Falha 3 — Certificado de cliente revogado

- **Data / hora início:** 2026-12-11
- **Autor(es):** Felipe Macedo
- **Máquina:** Felipe — Windows 11 + WSL 2 (Ubuntu), Docker Desktop
- **Ficha:** 07 — loja.mercado-cedro.lab
- **Branch:** `falhas`

## Hipótese (escrita ANTES de executar)

Gerar e publicar a CRL não basta: o Nginx só relê `ssl_crl` no reload, então o admin continuará entrando até o reload. Depois do reload, a primeira requisição será recusada (HTTP 400, "The SSL certificate error", porque a verificação falha no handshake). Tempo esperado entre revogar e rejeitar: ~1–2 s com reload imediato.

## Comandos executados

```bash
# Parte 1 — revogar o admin SEM recarregar o Nginx
SEM_RELOAD=1 falhas/f3-cliente-revogado.sh admin

# Parte 2 — recarregar manualmente e observar
RAIZ=ca/raiz/certs/raiz.cert.pem; D=https://loja.mercado-cedro.lab
CERT=cliente/admin/admin.cert.pem; KEY=cliente/admin/admin.curl.key.pem
echo "reload em $(date +%T.%N)"; docker compose -f servidor/docker-compose.yml exec -T nginx nginx -s reload
for i in $(seq 1 10); do C=$(curl -s -o /dev/null -w "%{http_code}" --cacert $RAIZ --cert $CERT --key $KEY $D/admin); echo "$(date +%T.%N) HTTP $C"; [ "$C" != "200" ] && break; sleep 0.5; done
docker compose -f servidor/docker-compose.yml logs nginx | grep -i revoked | tail -2

# Parte 3 — medição limpa (revogar + publicar + reload imediato) com certificado de teste
cliente/01-gerar-chave-csr.sh f3teste
ca/04-assinar-cliente.sh cliente/f3teste/f3teste.csr.pem f3teste
cliente/02-exportar-p12.sh f3teste
falhas/f3-cliente-revogado.sh f3teste
```

## Evidência

### Parte 1 — revogado, mas sem reload

```
==== Antes: /admin com o certificado de admin ====
HTTP 200
T0 (início da revogação): 2026-12-11 13:28:50
Revoking Certificate 432504AADD15C2FA2F4392BD3FE50463.
Database updated
CRL gerada e publicada em .087319526 s
Ainda aceito antes do reload? HTTP 200

Ainda aceito após 60 s (o Nginx só relê a CRL no reload).

==== Evidências ====
Revoked Certificates:
    Serial Number: 432504AADD15C2FA2F4392BD3FE50463
        Revocation Date: Dec 11 17:28:50 2026 GMT
            X509v3 CRL Reason Code:
                Affiliation Changed
error 23 at 0 depth lookup: certificate revoked
error cliente/admin/admin.cert.pem: verification failed
```

### Parte 2 — reload manual

```
reload em 13:30:51.963160614
[notice] 42#42: signal process started
13:30:52.347255099 HTTP 200
13:30:52.876778742 HTTP 400

nginx-1 | [info] client SSL certificate verify error: (23:certificate revoked) while reading client request headers,
          client: 172.19.0.1, server: loja.mercado-cedro.lab, request: "GET /admin HTTP/1.1"
```

### Parte 3 — medição com reload imediato

```
==== Antes: /admin com o certificado de f3teste ====
HTTP 200
T0 (início da revogação): 2026-12-11 13:31:58
Revoking Certificate 432504AADD15C2FA2F4392BD3FE50467.
CRL gerada e publicada em .077932918 s
Ainda aceito antes do reload? HTTP 200
[notice] 60#60: signal process started
Nginx recarregado em .344883706 s
Primeira recusa: HTTP 400 após 1.409664351 s desde a revogação (tentativa 2)
```

### Resumo dos tempos

| Situação | Resultado |
|---|---|
| CRL publicada, Nginx **sem** reload | certificado revogado **continuou aceito** por mais de 60 s (indefinidamente) |
| Reload manual (`admin`) | recusado ≈ **0,9 s** após o reload |
| Revogação + publicação + reload imediato (`f3teste`) | CRL em 0,08 s · reload em 0,34 s · recusa em **1,41 s** |

## Conclusão

- A hipótese se confirmou? (x) sim ( ) parcialmente ( ) não
- Por quê: a revogação em si é imediata (o `openssl verify` já recusa com `error 23` logo após gerar a CRL), mas o Nginx carrega `ssl_crl` só no start ou reload. Sem reload, o certificado revogado continuou com acesso a `/admin`. Com reload, a recusa veio em cerca de 1 s. A resposta é HTTP 400 (e não 403) porque a verificação do certificado falha no handshake, antes de chegar à regra de `/admin`.
- Observações:
  - Em ambas as medições, a primeira requisição logo após o reload ainda foi aceita. O `nginx -s reload` é gradual: os processos antigos terminam as conexões em andamento enquanto os novos já usam a CRL nova.
  - Consequência para operação: o procedimento de revogação é revogar → gerar CRL → publicar → **recarregar o Nginx** (`servidor/atualizar-crl.sh` faz os quatro). O agendamento diário da CRL também precisa recarregar o Nginx; se a CRL vencer (`nextUpdate` = 7 dias), o Nginx passa a recusar **todos** os certificados de cliente.

## Correção

```bash
cliente/01-gerar-chave-csr.sh admin2
ca/04-assinar-cliente.sh cliente/admin2/admin2.csr.pem admin2
cliente/02-exportar-p12.sh admin2
curl -s -o /dev/null -w "HTTP %{http_code}\n" --cacert $RAIZ --cert cliente/admin/admin.cert.pem --key cliente/admin/admin.curl.key.pem $D/admin
curl -s -w "\n[HTTP %{http_code}]\n" --cacert $RAIZ --cert cliente/admin2/admin2.cert.pem --key cliente/admin2/admin2.curl.key.pem $D/admin | grep -oE "CN=[^<]*|serial <code>[^<]*|\[HTTP [0-9]+\]"
```

## Reteste

```
subject=O=Mercado Cedro LAB, OU=Administradores, CN=admin2
serial=432504AADD15C2FA2F4392BD3FE50468
notBefore=Dec 11 17:33:00 2026 GMT
notAfter=Jan 10 17:33:00 2027 GMT
X509v3 Extended Key Usage:
    TLS Web Client Authentication

--- admin (revogado)
HTTP 400
--- admin2 (novo)
CN=admin2,OU=Administradores,O=Mercado Cedro LAB
serial <code>432504AADD15C2FA2F4392BD3FE50468
[HTTP 200]
```

O administrador recebeu um par de chaves novo (gerado na máquina dele, como na etapa 3); o certificado antigo segue revogado.