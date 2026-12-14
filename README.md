# Servidor Web Seguro — Ficha 07 (Mercado Cedro)

| Item | Ficha 07 |
|---|---|
| Domínio principal | `loja.mercado-cedro.lab` |
| SANs | `loja.mercado-cedro.lab`, `pagamentos.mercado-cedro.lab`, `cdn.mercado-cedro.lab` |
| Validade | Raiz 10 anos · Intermediária 5 anos · Servidor 60 dias · Cliente 30 dias |
| Assinatura | CAs: RSA 3072 · Servidor e cliente: RSA 3072 (SHA-256) |
| TLS | TLS 1.2 e 1.3 (1.0/1.1 recusados) · Curva: secp256r1 · TLS 1.3: `TLS_AES_128_GCM_SHA256`, `TLS_AES_256_GCM_SHA384` · TLS 1.2: `ECDHE-RSA-AES128-GCM-SHA256`, `ECDHE-RSA-AES256-GCM-SHA384` |
| Argon2id | ~350 ms · memória máx. 192 MiB · 2 threads |

Os parâmetros ficam em [`ficha.env`](ficha.env); todos os scripts leem dali.

> Atenção ao terceiro SAN: é `cdn.mercado-cedro.lab` **com hífen** (no PDF a quebra de linha cai no hífen).

## Estrutura

```
ca/         CA raiz + intermediária (OpenSSL), emissão, CRL, revogação
cliente/    lado do administrador: gera a própria chave/CSR e o .p12
servidor/   Nginx + app em Docker Compose, certificados instalados, segredos (fora do Git)
app/        Flask: cadastro/login Argon2id, sessão HMAC, arquivos cifrados AES-GCM, benchmark
falhas/     scripts das 7 falhas controladas + configs inseguras do Nginx
caderno/    caderno de laboratório (um .md por etapa/falha)
```

## Pré-requisitos

- Linux ou macOS com `openssl` 3.x, `curl`, `bc`, Python 3.11+, Docker + Docker Compose
- `pip install -r app/requirements.txt` (para benchmark e falhas 5/6)
- Para a falha 4: `git clone --depth 1 https://github.com/testssl/testssl.sh.git falhas/testssl.sh`
  (precisa de `hexdump` e `dig`: pacotes `bsdextrautils` e `dnsutils` no Ubuntu)
- `/etc/hosts` de cada máquina que acessa o servidor (troque pelo IP do servidor se for outra máquina):
  ```
  127.0.0.1  loja.mercado-cedro.lab pagamentos.mercado-cedro.lab cdn.mercado-cedro.lab
  ```

## Parte 1 — construção (na ordem)

Os scripts pedem as senhas interativamente. Para não digitar toda hora numa sessão,
`export ROOT_PASS=... INT_PASS=...` no terminal (não coloque em arquivo).

```bash
# Etapa 2 — CA
ca/01-criar-raiz.sh
ca/02-criar-intermediaria.sh
# → depois, mova ca/raiz/private/ para um pendrive ("offline") e só traga de volta quando a raiz precisar assinar

# Etapa 3 — certificados
ca/03-emitir-servidor.sh                                    # servidor (SANs da ficha, 60 dias)
cliente/01-gerar-chave-csr.sh admin                         # NA MÁQUINA DO ADMIN: chave nunca sai dela
ca/04-assinar-cliente.sh cliente/admin/admin.csr.pem admin  # CA assina só a CSR (30 dias)
cliente/02-exportar-p12.sh admin                            # NA MÁQUINA DO ADMIN: gera admin.p12

# Etapa 4 — CRL
ca/05-gerar-crl.sh
ca/07-teste-descartavel.sh                                  # revoga um certificado descartável

# Etapas 5–8 — servidor e app
app/benchmark_argon2.py                                     # etapa 6: escolhe t/m/p e preenche o caderno
servidor/instalar-certs.sh
servidor/gerar-segredos.sh                                  # SESSION_KEY e MASTER_KEY (fora do Git)
cd servidor && docker compose up -d --build
```

Agende a atualização da CRL (o Nginx recusa **todos** os certificados de cliente se a CRL vencer):
```
15 3 * * *  INT_PASS=... /caminho/do/repo/servidor/atualizar-crl.sh >> /var/log/crl.log 2>&1
```

### Verificações rápidas

```bash
RAIZ=ca/raiz/certs/raiz.cert.pem; D=loja.mercado-cedro.lab
openssl x509 -in ca/intermediaria/certs/intermediaria.cert.pem -noout -text   # extensões
openssl verify -CAfile $RAIZ ca/intermediaria/certs/intermediaria.cert.pem
openssl verify -CAfile $RAIZ -untrusted ca/intermediaria/certs/intermediaria.cert.pem ca/emitidos/servidor/servidor.cert.pem
openssl crl -in ca/intermediaria/crl/intermediaria.crl.pem -noout -text
echo | openssl s_client -connect $D:443 -servername $D -CAfile $RAIZ -verify_hostname $D   # TLSv1.3, prime256v1
echo | openssl s_client -connect $D:443 -servername $D -CAfile $RAIZ -tls1_2                  # TLSv1.2, ECDHE-RSA-AES*-GCM
echo | openssl s_client -connect $D:443 -tls1_1 -cipher 'ALL:@SECLEVEL=0'                   # recusado
falhas/testssl.sh/testssl.sh --add-ca $RAIZ -p -E -f -S $D:443
curl --cacert $RAIZ -I https://$D/                                    # HSTS
curl --cacert $RAIZ -o /dev/null -w '%{http_code}\n' https://$D/admin # 403 sem certificado
curl --cacert $RAIZ --cert cliente/admin/admin.cert.pem --key cliente/admin/admin.curl.key.pem https://$D/admin
```

### Navegador do laboratório

- Firefox: Configurações → Privacidade e Segurança → Certificados → Ver certificados →
  **Autoridades** → Importar `ca/raiz/certs/raiz.cert.pem` (confiar para sites);
  **Seus certificados** → Importar `cliente/admin/admin.p12`.
- Não desative nenhuma verificação.
- Como o pedido de certificado de cliente acontece no handshake, o navegador pode oferecer o
  certificado já na página inicial; pode cancelar — só `/admin` exige.

## Parte 2 — falhas controladas

Façam numa branch: `git switch -c falhas`. Cada script imprime os próximos passos.

| # | Script | Como subir a falha (em `servidor/`) |
|---|---|---|
| 1 | `falhas/f1-expirado-san.sh` | `TLS_DIR=../falhas/saida/f1-expirado/tls docker compose up -d --force-recreate nginx` (idem `f1-san-errado`) |
| 2 | `falhas/f2-intermediaria-sem-restricoes.sh` | `TLS_DIR=../falhas/saida/f2/tls docker compose up -d --force-recreate nginx` |
| 3 | `falhas/f3-cliente-revogado.sh` | (o próprio script revoga, publica, recarrega e mede) |
| 4 | `falhas/f4-tls-antigo.sh antes\|falha\|depois` | `NGINX_CONF=../falhas/nginx-falha4.conf docker compose up -d --force-recreate nginx` |
| 5 | `python3 falhas/f5_senhas_fracas.py` | (offline) |
| 6 | `python3 falhas/f6_nonce_reutilizado.py` | app: `FALHA_NONCE_FIXO=1 docker compose up -d --force-recreate app` e `--app arq1.bin arq2.bin` |
| 7 | `falhas/f7-cookie-token.sh falha\|correto` | `FALHA_COOKIE_INSEGURO=1 FALHA_TOKEN_SEM_HMAC=1 NGINX_CONF=../falhas/nginx-falha7.conf docker compose up -d --force-recreate` |

`falhas/testar-clientes.sh` testa curl, `openssl s_client` (normal e `-x509_strict`),
Python (`ssl.create_default_context`) e Go (se instalado).

Correção de todas: `docker compose up -d --force-recreate` sem as variáveis (volta à config segura).

## Regras

- Nada de chave, senha, `.p12` ou `app.env` no Git (ver `.gitignore`); confira com `git status` antes de cada commit.
- Dados 100% sintéticos. As chaves não saem do laboratório.
- Ao final do projeto, apague `cliente/*/**.curl.key.pem` (cópia sem senha usada só nos testes).
