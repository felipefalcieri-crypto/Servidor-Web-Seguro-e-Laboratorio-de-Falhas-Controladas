# Alteração — Suporte a TLS 1.2

- **Data / hora início:** 2026-12-13
- **Autor(es):** Felipe Macedo
- **Máquina:** Felipe — Windows 11 + WSL 2 (Ubuntu), Docker Desktop
- **Ficha:** 07 — loja.mercado-cedro.lab
- **Motivo:** novo requisito do projeto — aceitar TLS 1.2; TLS 1.0 e 1.1 devem continuar gerando erro.

## Hipótese (escrita ANTES de executar)

Com `ssl_protocols TLSv1.2 TLSv1.3` e `ssl_ciphers ECDHE-RSA-AES128-GCM-SHA256:ECDHE-RSA-AES256-GCM-SHA384`:
- TLS 1.2 será aceito, negociando `ECDHE-RSA-AES*-GCM` com `prime256v1`; TLS 1.3 continua igual.
- TLS 1.0 e 1.1 continuarão recusados com `alert protocol version` (alerta 70).
- Em TLS 1.2, suítes CBC, de RSA estático e ChaCha20 serão recusadas com `handshake failure` (alerta 40); um cliente só com X25519 também.
- O testssl vai mostrar `TLS 1.2 offered (OK)`, apenas as duas suítes GCM no 1.2, nenhuma assinatura com SHA-1, e as checagens de vulnerabilidade (BEAST, Lucky13, ROBOT, SWEET32) como `not vulnerable`.
- mTLS em `/admin` funcionará igual em TLS 1.2 (403 sem certificado, 200 com o `admin2`).

## O que mudou na configuração

`servidor/nginx/nginx.conf`:

```nginx
ssl_protocols TLSv1.2 TLSv1.3;                               # 1.0 e 1.1 continuam recusados
ssl_ecdh_curve prime256v1;                                   # secp256r1 (vale para 1.2 e 1.3)
ssl_conf_command Ciphersuites TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384;   # TLS 1.3 (sem mudança)
ssl_ciphers ECDHE-RSA-AES128-GCM-SHA256:ECDHE-RSA-AES256-GCM-SHA384;           # TLS 1.2: só ECDHE + AES-GCM
ssl_conf_command SignatureAlgorithms rsa_pss_rsae_sha256:rsa_pss_rsae_sha384:rsa_pss_rsae_sha512:RSA+SHA256:RSA+SHA384:RSA+SHA512;
```

Por que só essas duas suítes no TLS 1.2:
- **ECDHE:** mantém *forward secrecy*; ficam de fora as suítes de troca de chave RSA estática (e, com elas, o ROBOT).
- **AES-GCM (AEAD):** mesma família de cifra do TLS 1.3 da ficha; ficam de fora CBC (BEAST, Lucky13, vistos na falha 4) e ChaCha20 (fora da ficha).
- **RSA:** o certificado do servidor é RSA 3072, então só `ECDHE-RSA-*` faz sentido.
- **Assinaturas:** sem a diretiva `SignatureAlgorithms`, o TLS 1.2 ofereceria `RSA+SHA1` e `RSA+SHA224`, como apareceu na falha 4.

Também foram atualizados `ficha.env`, `README.md` e `falhas/f4-tls-antigo.sh`, que passou a testar as duas suítes AEAD do TLS 1.2.

## Comandos executados

```bash
python3 aplicar-tls12.py
cd servidor && docker compose up -d --force-recreate && cd ..
RAIZ=ca/raiz/certs/raiz.cert.pem; D=loja.mercado-cedro.lab
falhas/f4-tls-antigo.sh tls12
grep -E "TLS 1|sig_algs|Elliptic|Client Auth" falhas/saida/f4/testssl-tls12.txt
sed -n '/Testing ciphers per protocol/,/Done/p' falhas/saida/f4/testssl-tls12.txt | grep -E "^ x|TLSv"
echo | openssl s_client -connect $D:443 -servername $D -CAfile $RAIZ -tls1_2 2>&1 | grep -E "Cipher is|Temp Key|Peer signature|Verify return"
for c in ECDHE-RSA-CHACHA20-POLY1305 AES128-GCM-SHA256 DHE-RSA-AES128-GCM-SHA256; do printf "%-30s " $c; echo | openssl s_client -connect $D:443 -tls1_2 -cipher "$c:@SECLEVEL=0" 2>&1 | grep -oE "Cipher is [^ ]+|alert [a-z ]+" | head -1; done
printf "%-30s " "TLS 1.2 só X25519"; echo | openssl s_client -connect $D:443 -tls1_2 -groups X25519 2>&1 | grep -oE "Cipher is [^ ]+|alert [a-z ]+" | head -1
printf "%-30s " "TLS 1.2 só RSA+SHA1"; echo | openssl s_client -connect $D:443 -tls1_2 -sigalgs RSA+SHA1 -cipher 'DEFAULT:@SECLEVEL=0' 2>&1 | grep -oE "Cipher is [^ ]+|alert [a-z ]+" | head -1
curl -s --tlsv1.2 --tls-max 1.2 -o /dev/null -w "1.2 sem cert: %{http_code}\n" --cacert $RAIZ https://$D/admin
curl -s --tlsv1.2 --tls-max 1.2 -w " [1.2 HTTP %{http_code}]\n" --cacert $RAIZ --cert cliente/admin2/admin2.cert.pem --key cliente/admin2/admin2.curl.key.pem https://$D/admin | grep -oE "CN=[^<]*|\[1.2.*\]"
falhas/testssl.sh/testssl.sh --add-ca $RAIZ -U $D:443 | tee falhas/saida/tls12-vulns.txt | grep -E "BEAST|LUCKY13|ROBOT|SWEET32|POODLE|FALLBACK|Renegotiation"
```

## Evidência

### Protocolos e suítes (`f4-tls-antigo.sh tls12`)

```
# Falha 4 — tls12 — 2026-12-13 23:14:10
tls1    RECUSADO alert protocol version
tls1_1  RECUSADO alert protocol version
tls1_2  ACEITO   TLSv1.2  ECDHE-RSA-AES256-GCM-SHA384
tls1_3  ACEITO   TLSv1.3  TLS_AES_256_GCM_SHA384

Suítes AEAD em TLS 1.2 (aceitas desde a alteração TLS 1.2):
  ECDHE-RSA-AES128-GCM-SHA256: aceita
  ECDHE-RSA-AES256-GCM-SHA384: aceita

Suítes CBC oferecidas em TLS 1.2:
  ECDHE-RSA-AES128-SHA: recusada
  ECDHE-RSA-AES256-SHA: recusada
  ECDHE-RSA-AES128-SHA256: recusada
  AES128-SHA: recusada
  AES256-SHA: recusada
```

### Detalhes do TLS 1.2 e suítes recusadas

```
Peer signature type: rsa_pss_rsae_sha256
Peer Temp Key: ECDH, prime256v1, 256 bits
New, TLSv1.2, Cipher is ECDHE-RSA-AES256-GCM-SHA384
    Verify return code: 0 (ok)

ECDHE-RSA-CHACHA20-POLY1305    alert handshake failure
AES128-GCM-SHA256              alert handshake failure
DHE-RSA-AES128-GCM-SHA256      alert handshake failure
TLS 1.2 só X25519              alert handshake failure
TLS 1.2 só RSA+SHA1            alert handshake failure
```

### mTLS em TLS 1.2

```
1.2 sem cert: 403
CN=admin2,OU=Administradores,O=Mercado Cedro LAB
[1.2 HTTP 200]
```

### testssl — protocolos, assinaturas e suítes

```
 TLS 1      not offered
 TLS 1.1    not offered
 TLS 1.2    offered (OK)
 TLS 1.3    offered (OK): final
 Elliptic curves offered:     prime256v1
 TLS 1.2 sig_algs offered:    RSA-PSS-RSAE+SHA512 RSA-PSS-RSAE+SHA384 RSA-PSS-RSAE+SHA256 RSA+SHA512 RSA+SHA384 RSA+SHA256
 TLS 1.3 sig_algs offered:    RSA-PSS-RSAE+SHA512 RSA-PSS-RSAE+SHA384 RSA-PSS-RSAE+SHA256
 Client Authentication        optional
 CA List for Client Auth      CN=Mercado Cedro Intermediaria LAB,OU=Seguranca de Dados - Ficha 07,O=Mercado Cedro LAB,C=BR

TLSv1
TLSv1.1
TLSv1.2
 xc030   ECDHE-RSA-AES256-GCM-SHA384       ECDH 256   AESGCM      256      TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384
 xc02f   ECDHE-RSA-AES128-GCM-SHA256       ECDH 256   AESGCM      128      TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256
TLSv1.3
 x1302   TLS_AES_256_GCM_SHA384            ECDH 256   AESGCM      256      TLS_AES_256_GCM_SHA384
 x1301   TLS_AES_128_GCM_SHA256            ECDH 256   AESGCM      128      TLS_AES_128_GCM_SHA256
```

### testssl — vulnerabilidades

```
 ROBOT                                     Server does not support any cipher suites that use RSA key transport
 Secure Renegotiation (RFC 5746)           supported (OK)
 Secure Client-Initiated Renegotiation     not vulnerable (OK)
 POODLE, SSL (CVE-2014-3566)               not vulnerable (OK)
 TLS_FALLBACK_SCSV (RFC 7507)              No fallback possible (OK), no protocol below TLS 1.2 offered
 SWEET32 (CVE-2016-2183, CVE-2016-6329)    not vulnerable (OK)
 BEAST (CVE-2011-3389)                     not vulnerable (OK), no SSL3 or TLS1
 LUCKY13 (CVE-2013-0169), experimental     not vulnerable (OK)
```

Arquivos completos: `falhas/saida/f4/testssl-tls12.txt` e `falhas/saida/tls12-vulns.txt`.

## Conclusão

- A hipótese se confirmou? (x) sim ( ) parcialmente ( ) não
- Por quê: o servidor passou a aceitar TLS 1.2 apenas com `ECDHE-RSA-AES128-GCM-SHA256` e `ECDHE-RSA-AES256-GCM-SHA384`, em `prime256v1`, com assinatura RSA-PSS. TLS 1.0 e 1.1 continuam recusados com `alert protocol version`. Em TLS 1.2, ChaCha20, troca de chave RSA estática (`AES128-GCM-SHA256`), DHE, as 5 suítes CBC, cliente só com X25519 e cliente só com SHA-1 foram todos recusados com `handshake failure`. O testssl confirma: só as duas suítes GCM no 1.2, nenhuma assinatura com SHA-1 ou SHA-224, e BEAST, Lucky13, ROBOT, SWEET32 e POODLE como não vulneráveis. O mTLS funciona igual em TLS 1.2 (403 sem certificado, 200 com o `admin2`).
- Comparação com a falha 4: lá, liberar TLS 1.2 junto com CBC trouxe Lucky13, troca de chave sem *forward secrecy* e `RSA+SHA1`. Aqui, o mesmo protocolo foi liberado sem nenhum desses problemas, porque a segurança vem das suítes e assinaturas permitidas, não só da versão do protocolo.
- Observações:
  - Com TLS 1.2 disponível, o testssl (que usa um OpenSSL 1.0.2 embutido, sem TLS 1.3) passou a detectar o pedido de certificado de cliente (`Client Authentication: optional`) na configuração normal.
  - O Chrome continua usando TLS 1.3, que é a versão mais alta suportada pelos dois lados; o TLS 1.2 serve a clientes que não falam 1.3.
  - Os registros "antes" e "depois" da falha 4 foram feitos com a configuração anterior (só TLS 1.3) e continuam valendo como histórico.
  - Uma primeira execução do teste, com o Docker Desktop fechado, mostrou tudo "RECUSADO" sem motivo (não havia servidor). Ela foi descartada e repetida com os contêineres no ar.