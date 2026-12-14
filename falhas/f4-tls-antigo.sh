#!/usr/bin/env bash
# FALHA 4 — versões antigas de TLS e suítes fracas (CBC).
# Uso: ./f4-tls-antigo.sh <rotulo>      ex.: ./f4-tls-antigo.sh antes | falha | depois
# Fluxo sugerido (em servidor/):
#   ../falhas/f4-tls-antigo.sh antes
#   NGINX_CONF=../falhas/nginx-falha4.conf docker compose up -d --force-recreate nginx
#   ../falhas/f4-tls-antigo.sh falha
#   docker compose up -d --force-recreate nginx        # correção
#   ../falhas/f4-tls-antigo.sh depois
source "$(dirname "$0")/comum.sh"
ROT="${1:?informe um rótulo: antes, falha ou depois}"
D="$SAIDA/f4"; mkdir -p "$D"
REL="$D/$ROT.txt"
CLI_CIPHERS='ALL:@SECLEVEL=0'

{
  echo "# Falha 4 — $ROT — $(date '+%F %T')"
  for v in tls1 tls1_1 tls1_2 tls1_3; do
    if [ "$v" = tls1_3 ]; then extra=(); else extra=(-cipher "$CLI_CIPHERS"); fi
    saida=$(echo | timeout 10 openssl s_client -connect "$DOMINIO:443" -servername "$DOMINIO" \
            -CAfile "$RAIZ" -"$v" "${extra[@]}" 2>&1 || true)
    proto=$(echo "$saida" | awk -F': *' '/^ *Protocol *:/{print $2; exit}')
    cifra=$(echo "$saida" | sed -n 's/.*Cipher is \([^ ]*\).*/\1/p' | head -1)
    if [ -n "$cifra" ] && [ "$cifra" != "0000" ] && [ "$cifra" != "(NONE)" ]; then
      printf '%-7s ACEITO   %s  %s\n' "$v" "$proto" "$cifra"
    else
      printf '%-7s RECUSADO %s\n' "$v" "$(echo "$saida" | grep -oE 'alert [a-z ]+|no protocols available|wrong version number' | head -1)"
    fi
  done
  echo
  echo "Suítes AEAD em TLS 1.2 (aceitas desde a alteração TLS 1.2):"
  for c in ECDHE-RSA-AES128-GCM-SHA256 ECDHE-RSA-AES256-GCM-SHA384; do
    r=$(echo | timeout 10 openssl s_client -connect "$DOMINIO:443" -servername "$DOMINIO" -tls1_2 \
        -cipher "$c" 2>&1 | sed -n 's/.*Cipher is \([^ ]*\).*/\1/p' | head -1 || true)
    [ -n "$r" ] && [ "$r" != "(NONE)" ] && echo "  $c: aceita" || echo "  $c: recusada"
  done
  echo
  echo "Suítes CBC oferecidas em TLS 1.2:"
  for c in ECDHE-RSA-AES128-SHA ECDHE-RSA-AES256-SHA ECDHE-RSA-AES128-SHA256 AES128-SHA AES256-SHA; do
    r=$(echo | timeout 10 openssl s_client -connect "$DOMINIO:443" -servername "$DOMINIO" -tls1_2 \
        -cipher "$c:@SECLEVEL=0" 2>&1 | sed -n 's/.*Cipher is \([^ ]*\).*/\1/p' | head -1 || true)
    [ -n "$r" ] && [ "$r" != "0000" ] && [ "$r" != "(NONE)" ] && echo "  $c: aceita" || echo "  $c: recusada"
  done
} | tee "$REL"

if command -v testssl.sh >/dev/null || [ -x "$FALHAS_DIR/testssl.sh/testssl.sh" ]; then
  T=$(command -v testssl.sh || echo "$FALHAS_DIR/testssl.sh/testssl.sh")
  titulo "testssl.sh (salvo em $D/testssl-$ROT.*)"
  rm -f "$D/testssl-$ROT".{html,json,txt}
  "$T" --quiet --color 0 --add-ca "$RAIZ" -p -E -f -S \
       --htmlfile "$D/testssl-$ROT.html" --jsonfile "$D/testssl-$ROT.json" \
       "$DOMINIO:443" | tee "$D/testssl-$ROT.txt" | grep -vE '^\s*$' | head -60
else
  echo
  echo "testssl.sh não encontrado. Instale com:"
  echo "  git clone --depth 1 https://github.com/testssl/testssl.sh.git $FALHAS_DIR/testssl.sh"
fi
echo "Relatório: $REL"
