# Convenção de status (PCT-38 / INT-30)

Estado conferido no banco vivo em 16/12/2026 (valores que existem hoje no tenant de teste; as colunas aceitam mais).

| Tabela | Grafia hoje | Exemplos |
|---|---|---|
| `animais` | MAIÚSCULAS, sem acento, `_` | `ATIVO`, `QUARENTENA`, `EM_EMBARQUE`, `EM_TRANSITO`, `VENDIDO`, `ABATIDO`, `MORTO` |
| `contas_pagar`, `contas_receber` | MAIÚSCULAS | `PENDENTE`, `PAGO` / `RECEBIDO`, `CANCELADO` |
| `sanidade` | MAIÚSCULAS | `REALIZADO`, `PENDENTE`, `CANCELADO` |
| `periodos_contabeis`, `periodos_rebanho` | MAIÚSCULAS | `ABERTO`, `FECHADO` |
| `lotes_compra` | MAIÚSCULAS, mas o DEFAULT da coluna é `Concluído` (com acento) | `CONCLUIDO`, `PENDENTE`, `CANCELADO` |
| `romaneios` | Capitalizado, com acento | `Pendente`, `Em Trânsito`, `Concluído` |
| `pedidos_venda`, `notas_saida` | inglês minúsculo | `pending`, `delivered`, `canceled` (há também `cancelled` em dados antigos) |
| Frota (`manutencao_frota` etc.) | inglês minúsculo | `cancelled`, `completed` |

## Regra para o que for novo
- Coluna nova de status: **MAIÚSCULAS, sem acento, `_` no lugar de espaço**, com `CHECK` listando os valores.
- Não mudar valores existentes por migration só por estética: telas, relatórios e RPCs comparam por texto. Quem precisar aceitar variações compara com `upper()`/`lower()` (como `get_sales_performance`, que já aceita `canceled`, `cancelled` e `cancelado`).
- Dado novo que atravessa módulos (romaneio → título → nota) deve ser lido por função (`fn_no_rebanho`, `fn_no_pasto`) e não por lista de status repetida em cada consulta.
- `lotes_compra`: o DEFAULT `Concluído` e o valor gravado `CONCLUIDO` divergem; a guarda de NF duplicada (índice `ux_lotes_compra_nf_fornecedor`) só exclui `CANCELADO`, então não depende dessa grafia.
