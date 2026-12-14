# Etapa 7 — Sessão (cookie + token HMAC)

- **Data / hora início:** 2026-12-11
- **Autor(es):** Felipe Macedo
- **Máquina:** Felipe — Windows 11 + WSL 2 (Ubuntu), Docker Desktop; Chrome no Windows
- **Ficha:** 07 — loja.mercado-cedro.lab

## Hipótese (escrita ANTES de executar)

O cookie `sessao` aparecerá no navegador com Secure, HttpOnly, SameSite=Strict e Max-Age=1800. Alterar qualquer parte do corpo do token (ex.: trocar o usuário) fará `/api/eu` responder 401, porque a assinatura HMAC-SHA-256 deixa de bater (comparada com `hmac.compare_digest`).

## Comandos executados

```bash
# navegador: login como "ana"; DevTools > Application > Cookies; Console: document.cookie
RAIZ=ca/raiz/certs/raiz.cert.pem; D=https://loja.mercado-cedro.lab
read -s -p "Senha da ana: " SENHA; echo
TOK=$(curl -s --cacert $RAIZ -D - -o /dev/null $D/login -d usuario=ana --data-urlencode "senha=$SENHA" | grep -o 'sessao=[^;]*' | cut -d= -f2)
curl -s --cacert $RAIZ -b "sessao=$TOK" $D/api/eu
FORJ=$(python3 falhas/f7_token.py "$TOK" | tail -1)
curl -s -w "  [HTTP %{http_code}]" --cacert $RAIZ -b "sessao=$FORJ" $D/api/eu
python3 falhas/f7_token.py "$TOK"
```

## Evidência

### Atributos do cookie (Chrome DevTools → Application → Cookies)

| Name | Domain | Path | HttpOnly | Secure | SameSite | Expires |
|---|---|---|---|---|---|---|
| sessao | loja.mercado-cedro.lab | / | ✓ | ✓ | Strict | 30 min após o login |

*(inserir print da aba Application)*

### Cookie invisível ao JavaScript (Console)

```
> document.cookie
< ''
```

*(inserir print do Console)*

### Token válido e token adulterado

```
Token: eyJ1IjoiYW5hIiwiZXhwIjoxNzk3MDEwNDEyfQ.ntdCkWKP27HWBamJoRNMx9kiCc9G09Z7PN6lnqbcnSM
--- token original
{"usuario":"ana"}
--- token adulterado
{"erro":"token ausente, inv\u00e1lido ou expirado"}  [HTTP 401]
```

```
$ python3 falhas/f7_token.py "$TOK"
original : {'u': 'ana', 'exp': 1797010412} | assinatura: ntdCkWKP27HWBamJ…
alterado : {'u': 'admin', 'exp': 1797095094}
eyJ1IjoiYWRtaW4iLCJleHAiOjE3OTcwOTUwOTR9.ntdCkWKP27HWBamJoRNMx9kiCc9G09Z7PN6lnqbcnSM
```

## Conclusão

- A hipótese se confirmou? (x) sim ( ) parcialmente ( ) não
- Por quê: o cookie tem HttpOnly (o JavaScript da página recebe `''` em `document.cookie`), Secure (só é enviado por HTTPS), SameSite=Strict (não é enviado em requisições vindas de outros sites) e expira em 30 minutos. O token original foi aceito; o mesmo token com usuário trocado para `admin` e expiração estendida em 24 h, mantendo a assinatura original, foi recusado com HTTP 401, porque o HMAC-SHA-256 recalculado com a `SESSION_KEY` não bate com a assinatura enviada.
- Observação: o corpo do token é só base64 (`eyJ1IjoiYW5hIi...` = `{"u":"ana",...}`), legível por qualquer um. O token é **assinado, não cifrado**: o HMAC garante integridade e autenticidade, não sigilo. Por isso ele carrega apenas o usuário e a expiração.
