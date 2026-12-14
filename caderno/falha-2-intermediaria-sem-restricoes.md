# Falha 2 — Intermediária sem pathLen e keyUsage

- **Data / hora início:** 2026-12-11
- **Autor(es):** Felipe Macedo
- **Máquina:** Felipe — Windows 11 + WSL 2 (Ubuntu), Docker Desktop; Chrome no Windows
- **Ficha:** 07 — loja.mercado-cedro.lab
- **Branch:** `falhas`

## Hipótese (escrita ANTES de executar)

Clientes com verificação padrão (curl, openssl s_client, Go) vão aceitar a cadeia, porque keyUsage ausente significa "sem restrição". Clientes estritos (Python 3.13+ com VERIFY_X509_STRICT, `openssl -x509_strict`) vão recusar. Sem pathlen, a intermediária ruim consegue criar uma sub-CA cujos certificados são aceitos; com a intermediária correta (pathlen:0) a mesma cadeia falha com `path length constraint exceeded`.

## Comandos executados

```bash
falhas/f2-intermediaria-sem-restricoes.sh
cd servidor
TLS_DIR=../falhas/saida/f2/tls docker compose up -d --force-recreate nginx
../falhas/testar-clientes.sh 2>&1 | tee ../falhas/saida/f2/clientes.txt
# Chrome: aba anônima nova → certificado → Detalhes → hierarquia
```

## Evidência

### Geração e verificação offline

```
==== a) Intermediária ruim assinada pela raiz (registrada no índice da raiz) ====
            X509v3 Basic Constraints:
                CA:TRUE
    Signature Algorithm: sha256WithRSAEncryption
(note a ausência de Key Usage e de pathlen)

==== b) Servidor emitido pela intermediária ruim ====
openssl verify (padrão):
falhas/saida/f2/srv-ruim.cert.pem: OK
openssl verify -x509_strict:
error 89 at 1 depth lookup: Basic Constraints of CA cert not marked critical
error 92 at 1 depth lookup: CA cert does not include key usage extension

==== c) A intermediária ruim cria uma sub-CA, que emite um certificado de servidor ====
Cadeia raiz → int-ruim → sub-CA → folha:
falhas/saida/f2/folha-subca.cert.pem: OK

==== c') Mesma tentativa com a intermediária correta (pathlen:0) ====
error 25 at 2 depth lookup: path length constraint exceeded
error falhas/saida/f2/folha-subca-boa.cert.pem: verification failed
```

### Servidor no ar com a cadeia ruim

```
==== curl (OpenSSL, verificação padrão) ====
HTTP 200

==== openssl s_client (verifica nome e encerra no erro) ====
depth=2 C=BR, O=Mercado Cedro LAB, OU=Seguranca de Dados - Ficha 07, CN=Mercado Cedro Raiz LAB
depth=1 O=Mercado Cedro LAB, CN=Intermediaria RUIM (falha 2)
depth=0 O=Mercado Cedro LAB, CN=loja.mercado-cedro.lab
Verify return code: 0 (ok)

==== openssl s_client -x509_strict ====
verify error:num=89:Basic Constraints of CA cert not marked critical
Verify return code: 89 (Basic Constraints of CA cert not marked critical)

==== Python 3.14.4 (ssl.create_default_context; 3.13+ usa VERIFY_X509_STRICT) ====
flags estritas: True
RECUSADO: Basic Constraints of CA cert not marked critical
```

Chrome (aba anônima nova): página carregada **sem aviso**. Hierarquia exibida: Mercado Cedro Raiz LAB → **Intermediaria RUIM (falha 2)** → loja.mercado-cedro.lab.

*(inserir prints: página aberta e hierarquia)*

### Resumo

| Cliente | Cadeia com intermediária ruim | Motivo |
|---|---|---|
| curl | **aceita** (HTTP 200) | extensão ausente = sem restrição (RFC 5280) |
| openssl s_client padrão | **aceita** (`0 ok`) | idem |
| Chrome | **aceita** (sem aviso) | idem |
| openssl `-x509_strict` | **recusa** | erros 89 (Basic Constraints não crítico) e 92 (CA sem Key Usage) |
| Python 3.14 (strict por padrão) | **recusa** | erro 89 |
| Sub-CA sob a intermediária ruim | **aceita** | sem `pathlen`, a CA pode criar outras CAs |
| Sub-CA sob a intermediária correta | **recusa** | erro 25, `path length constraint exceeded` |

## Conclusão

- A hipótese se confirmou? (x) sim ( ) parcialmente ( ) não
- Por quê: a mesma cadeia foi aceita por curl, OpenSSL padrão e Chrome e recusada por OpenSSL `-x509_strict` e Python 3.14, que liga `VERIFY_X509_STRICT` por padrão desde a 3.13. Pela RFC 5280, extensão ausente significa ausência de restrição, então os validadores comuns aceitam; os estritos exigem `basicConstraints` crítico e `keyUsage` presente em certificados de CA. O risco real apareceu no item c: sem `pathlen`, a intermediária ruim criou uma sub-CA cujos certificados para `loja.mercado-cedro.lab` verificam `OK` até a nossa raiz. Com a intermediária correta (`pathlen:0`), a mesma tentativa é recusada.
- Lição: como a maioria dos clientes (o navegador incluído) não barra a CA mal configurada, a proteção precisa estar na emissão: `basicConstraints = critical, CA:TRUE, pathlen:0` e `keyUsage = critical, keyCertSign, cRLSign`.
- Observação: Go não estava instalado na máquina; o Chrome foi usado como terceiro cliente "padrão".

## Correção

```bash
cd ~/ficha07
ca/06-revogar.sh --raiz falhas/saida/f2/int-ruim.cert.pem cACompromise
servidor/instalar-certs.sh
cd servidor && docker compose up -d --force-recreate nginx
../falhas/testar-clientes.sh 2>&1 | tee ../falhas/saida/f2/correcao.txt
cd ..
openssl verify -crl_check -CAfile ca/raiz/certs/raiz.cert.pem -CRLfile ca/raiz/crl/raiz.crl.pem falhas/saida/f2/int-ruim.cert.pem
openssl crl -in ca/raiz/crl/raiz.crl.pem -noout -text | sed -n '/Revoked Certificates/,/Signature Algorithm/p'
```

## Reteste

Revogação da intermediária ruim na CRL da raiz:

```
==== Revogando serial=978309A309859D06FACCDE32669CD30D (cACompromise) ====
Revoking Certificate 978309A309859D06FACCDE32669CD30D.
Database updated
Revogado em 2026-12-11 13:25:28

$ openssl verify -crl_check ... int-ruim.cert.pem
O=Mercado Cedro LAB, CN=Intermediaria RUIM (falha 2)
error 23 at 0 depth lookup: certificate revoked

$ openssl crl -in ca/raiz/crl/raiz.crl.pem -noout -text
Revoked Certificates:
    Serial Number: 978309A309859D06FACCDE32669CD30D
        Revocation Date: Dec 11 17:25:28 2026 GMT
            X509v3 CRL Reason Code:
                CA Compromise
```

Servidor de volta ao certificado correto:

```
==== curl (OpenSSL, verificação padrão) ====
HTTP 200
==== openssl s_client ====
depth=2 ... CN=Mercado Cedro Raiz LAB
depth=1 ... CN=Mercado Cedro Intermediaria LAB
depth=0 ... CN=loja.mercado-cedro.lab
Verify return code: 0 (ok)
==== openssl s_client -x509_strict ====
Verify return code: 0 (ok)
==== Python 3.14.4 ====
ACEITO: TLSv1.3 TLS_AES_256_GCM_SHA384
```

Observações sobre a correção:
- `openssl verify -crl_check_all` sobre o certificado do servidor ruim parou antes, com `error 3: unable to get certificate CRL`, porque a intermediária ruim nunca publicou CRL própria. Um cliente que exige revogação em todos os níveis não consegue validar nada emitido por ela.
- Revogar só protege clientes que consultam a CRL; curl e navegador, por padrão, não consultam CRL de CA privada. Por isso a correção tem duas partes: revogar a intermediária na CRL da raiz e retirar do servidor o certificado emitido por ela.
