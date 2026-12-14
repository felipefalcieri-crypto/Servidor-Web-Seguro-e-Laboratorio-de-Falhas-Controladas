# Etapa 8 — Dados em repouso (AES-GCM, DEK por arquivo)

- **Data / hora início:** 2026-12-11
- **Autor(es):** Felipe Macedo
- **Máquina:** Felipe — Windows 11 + WSL 2 (Ubuntu), Docker Desktop
- **Ficha:** 07 — loja.mercado-cedro.lab

## Hipótese (escrita ANTES de executar)

O arquivo gravado em `/dados/arquivos` não conterá o texto claro; alterar 1 byte do `.bin` fará o download falhar com erro de integridade (InvalidTag) sem entregar nenhum byte.

## Comandos executados

```bash
mkdir -p falhas/saida/etapa8
echo "PEDIDO 0001 - cliente sintetico - texto secreto de teste" > falhas/saida/etapa8/teste-etapa8.txt
curl -s -o /dev/null -w "upload: HTTP %{http_code}\n" --cacert $RAIZ -b "sessao=$TOK" -F arquivo=@falhas/saida/etapa8/teste-etapa8.txt $D/upload
cd servidor
docker compose exec app sh -c 'ls -l /dados/arquivos'
docker compose exec app sh -c 'grep -c "secreto" /dados/arquivos/*.bin || echo "texto claro NAO encontrado no disco"'
docker compose exec app sh -c 'od -c /dados/arquivos/*.bin | head -6'
cd ..
ID=28828e6835c64a2f968627b0ea83ccf8
curl -s --cacert $RAIZ -b "sessao=$TOK" $D/arquivos/$ID -o falhas/saida/etapa8/baixado.txt
cmp falhas/saida/etapa8/teste-etapa8.txt falhas/saida/etapa8/baixado.txt && echo "IDÊNTICO ao original"
docker compose -f servidor/docker-compose.yml exec app python -c "import glob;p=glob.glob('/dados/arquivos/*.bin')[0];b=bytearray(open(p,'rb').read());b[-20]^=1;open(p,'wb').write(b);print('1 byte alterado em',p)"
curl -s -w "\n[HTTP %{http_code}]\n" --cacert $RAIZ -b "sessao=$TOK" $D/arquivos/$ID | grep -oE "Falha de integridade[^<]*|\[HTTP [0-9]+\]"
docker compose -f servidor/docker-compose.yml logs app | grep -E "upload|INTEGRIDADE"
```

## Evidência

### Upload e arquivo no disco

```
PEDIDO 0001 - cliente sintetico - texto secreto de teste
upload: HTTP 303

$ docker compose exec app sh -c 'ls -l /dados/arquivos'
-rw-r--r-- 1 app app 149 Dec 11 17:06 28828e6835c64a2f968627b0ea83ccf8.bin

$ docker compose exec app sh -c 'grep -c "secreto" /dados/arquivos/*.bin || echo ...'
0
texto claro NAO encontrado no disco

$ docker compose exec app sh -c 'od -c /dados/arquivos/*.bin | head -6'
0000000   F   C   0   7   _ 257 253 236   } 264 326 253 245   y   o 211
0000020 270 242   1 031 026 316 023   H 373  \0   "   z   > 027 273  \t
0000040   n   7 230   Z   t   I   n 220   E   x   6 362   + 252 365   W
0000060   _   B 310 347 265 377   ^ 265 026 250   = 347 322   S   [ 352
0000100   / 205   a 301   '   X   s   ?   a 353   / 305   [   - 372 342
0000120 205 252 334 261     341   ?   H 004   g   ;   o 257   $  \r   .
```

Tamanho do `.bin` (149 bytes) conferido com o formato:

| Parte | Bytes |
|---|---|
| Cabeçalho `FC07` | 4 |
| Nonce da chave mestra (KEK) | 12 |
| DEK cifrada (32) + tag (16) | 48 |
| Nonce do arquivo | 12 |
| Texto cifrado (= tamanho do original) | 57 |
| Tag GCM do arquivo | 16 |
| **Total** | **149** |

### Download íntegro

```
$ cat falhas/saida/etapa8/baixado.txt
PEDIDO 0001 - cliente sintetico - texto secreto de teste
$ cmp teste-etapa8.txt baixado.txt && echo "IDÊNTICO ao original"
IDÊNTICO ao original
```

### Alteração de 1 bit no disco

```
1 byte alterado em /dados/arquivos/28828e6835c64a2f968627b0ea83ccf8.bin
Falha de integridade: o arquivo foi alterado em disco. Nada foi entregue.
[HTTP 500]

app-1  | 2026-12-11 17:06:14,964 INFO upload usuario=ana id=28828e6835c64a2f968627b0ea83ccf8 bytes=57
app-1  | 2026-12-11 17:08:16,769 ERROR INTEGRIDADE VIOLADA arquivo=28828e6835c64a2f968627b0ea83ccf8
```

## Conclusão

- A hipótese se confirmou? (x) sim ( ) parcialmente ( ) não
- Por quê: o conteúdo enviado não aparece no disco (o `grep` não encontra "secreto" e o `od` mostra só bytes ilegíveis depois do cabeçalho). O arquivo tem exatamente o tamanho esperado do formato envelope: o texto cifrado no GCM tem o mesmo tamanho do original (57 bytes), mais nonces, a DEK embrulhada e as tags. O download devolve o conteúdo idêntico ao original. Alterar 1 bit do `.bin` fez o AES-GCM rejeitar a tag antes de devolver qualquer byte: o usuário recebeu só a mensagem de erro (HTTP 500), e o app registrou `INTEGRIDADE VIOLADA`.
- Como funciona: cada arquivo recebe uma DEK aleatória de 256 bits e um nonce de 96 bits novo; o id do arquivo entra como AAD (trocar dois `.bin` de lugar também é detectado); a DEK é cifrada com a chave mestra (`MASTER_KEY`, fora do Git) com AES-GCM. Trocar a chave mestra exige só re-embrulhar as DEKs, não recifrar os arquivos.
