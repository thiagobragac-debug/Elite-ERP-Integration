# Auditoria 2026-12-08 — Bloco 04: Estoque e Compras & Cotação

Escopo: `src/pages/Inventory/*`, `src/pages/Purchasing/*`, formulários usados por essas telas (`src/components/Forms/*`, `src/components/Modals/AuditExecutionModal.tsx`), `src/lib/movimentacaoEstoque.ts`, `src/lib/estoqueDeposito.ts`, `src/lib/estoqueErros.ts`, `src/utils/unidades.ts`, `src/utils/inventarioCategorias.ts`, `src/utils/parseNFeXML.ts`, rotas, e o servidor (RPCs, gatilhos, RLS).

Método: somente leitura. As funções, gatilhos, colunas, restrições e políticas citadas foram conferidas **no banco vivo** em 2026-12-08 (`pg_get_functiondef`, `pg_policies`, `pg_constraint`, `information_schema`), não só nas migrations. Onde digo "função viva", é a definição que está rodando hoje. Nada foi testado no navegador nesta rodada: o que depende de clique está na seção "Precisa de teste ao vivo".

Regra para quem for implementar: neste projeto migration **não** é aplicada com `supabase db push`. Escreva o arquivo em `supabase/migrations/` com prefixo posterior a `20261217100000`, ensaie em transação com `ROLLBACK` e entregue ao dono para aplicar. O razão `movimentacoes_estoque` é imutável (UPDATE e DELETE são bloqueados por gatilho): correção de dado antigo é sempre por contra-lançamento ou por cálculo na leitura, nunca por UPDATE.

---

## Resumo

1. **Estoque: nota 6,5/10.** O núcleo está sólido: razão imutável, custo médio por depósito decidido no INSERT, trava de saldo negativo com lock, trava retroativa, bloqueio de vencido, FEFO derivado do razão, inventário por lote com trava de depósito, permissão `logistica` imposta no servidor.
2. O que derruba a nota do Estoque: a transferência sem lote escolhido apaga lote e validade no destino (EST-02); a saída com lote aceita quantidade acima do saldo do lote (EST-03); o cadastro não tem o campo "controla lote" (EST-06); não existe tela que liste os lotes a vencer (EST-09); centro de custo, máquina e talhão da saída são digitados e descartados (EST-07).
3. **Achado mais grave do bloco (EST-01):** a margem do romaneio calcula o custo de nutrição somando `movimentacoes_estoque.custo_total` de saídas com `lote_pecuario_id`. O trato (`apply_nutrition_feed`) não grava nenhum dos dois campos e a saída manual não grava `custo_total`. Resultado: `custo_nutricao` da margem é sempre zero.
4. **Compras: nota 5,5/10.** O encadeamento solicitação → cotação → pedido → nota existe e a nota de entrada é atômica (estoque, itens com lote, custo rateado, parcelas, Funrural, recebimento parcial). É a parte boa.
5. O que derruba a nota de Compras: a alçada do pedido é contornável por quatro caminhos (COM-01) e a triagem da solicitação por um (COM-02); solicitação com vários itens vira cotação só do primeiro (COM-03); não há conferência de preço e quantidade da nota contra o pedido (COM-05); IPI, ICMS-ST e seguro do XML ficam fora do custo do estoque (COM-06); a unidade do XML (saco, caixa) é trocada pela do cadastro sem converter a quantidade (COM-16); retenções de serviço não viram guias e o Funrural é retido mesmo quando o cliente é pessoa física (COM-17, COM-18).
6. Integração com o financeiro: os títulos nascem da nota, mas sem categoria financeira, sem número do documento e sem data de emissão; no LCDPR entram com natureza genérica e documento nulo (COM-07).
7. Decorativo ou fictício confirmado: 5 botões sem ação no painel de Compras, "Saving" calculado errado com gráfico fabricado, nota (estrelas) do fornecedor derivada do valor gasto, mapa de fornecedores com coordenadas inventadas, botão "DIVERGÊNCIAS" e aba "Fiscal" das notas, aba "Análise de Fluxo" das movimentações, "Safra / Projeto" da solicitação, "Gerar Financeiro", parcelas e natureza da operação do pedido.
8. A tela "Análise de preço" (`PriceAnalysis.tsx`) não tem rota nem menu e consulta colunas que não existem (COM-10): o sistema não tem histórico de preço utilizável.
9. SaaS: isolamento entre empresas está correto (RLS por `tenant_id` em todas as tabelas do bloco). Isolamento por fazenda e permissão de leitura por módulo existem só na tela (EST-12, COM-11). Limite de plano é só menu e guarda de rota (EST-26).
10. Contagem: 53 achados — 2 P0, 21 P1, 28 P2, 2 P3. Ordem sugerida de execução: EST-01, EST-02, COM-01, COM-02, EST-03, EST-04, COM-06, COM-07, COM-05, COM-03, EST-06, EST-09, depois o restante dos P1.

---

## Inventário de telas, modais e botões

Situação: **ok** (tem handler, grava, valida, trata erro e respeita permissão) · **com defeito** · **incompleto** · **decorativo** (não grava nada ou mostra dado fictício) · **n/v** (não verificado em detalhe nesta rodada).

### Estoque

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| Painel `/estoque/dashboard` | Seletor de depósito | Filtra curva ABC e cobertura; não filtra os 4 indicadores nem os itens críticos | com defeito | EST-20 |
| Painel | VALORAÇÃO TOTAL | Recalcula e mostra o capital imobilizado real | ok | — |
| Painel | Card "Vencimentos próximos" | Mostra só a contagem; não abre lista | incompleto | EST-09 |
| Painel | Itens críticos + SOLICITAR COMPRA | Navega para `/compras/solicitacao` sem levar os itens | incompleto | EST-11 |
| Painel | VER LOG | Abre Movimentações | ok | — |
| Painel | Curva ABC | Só classe A, 5 itens; sem fazenda quando "todos os depósitos" | incompleto | EST-20 |
| Painel | Cobertura de estoque | 4 itens com até 15 dias; sem fazenda quando "todos os depósitos" | incompleto | EST-20 |
| Insumos `/estoque/insumo` | NOVO ITEM (ProductForm) | Cria produto; estoque inicial vira ENTRADA no razão pelo custo padrão | ok, com lacunas de cadastro | EST-06, EST-14 |
| Insumos | Editar | Carrega o cadastro completo e grava | ok | — |
| Insumos | Excluir / Inativar | Sem histórico exclui (soft); com histórico inativa; barra com saldo | ok | — |
| Insumos | Abas Todos / Insumos / Serviços | "Insumos" não filtra e zera a categoria exibida; "Serviços" nunca lista nada | com defeito | EST-08 |
| Insumos | Filtros avançados | Categorias, status, faixa de saldo e de custo não filtram a lista (só a exportação) | com defeito | EST-08 |
| Insumos | Exportar CSV / XLSX / PDF | Exporta com saldo da fazenda; depois de "limpar filtros" volta vazio | com defeito | EST-08 |
| Insumos | MOVIMENTAÇÃO | Abre MovementForm em saída | ok | — |
| Insumos | Solicitar compra (carrinho) | Chama `generate_auto_purchase_request`; repõe só até o mínimo; botão fica preso em "solicitada" | com defeito | EST-11 |
| Insumos | Dossiê | 30 últimos lançamentos do item | ok (limitado) | EST-23 |
| Insumos | Barra de nível e minigráficos dos cards | Barra usa `estoque_maximo`, que não existe; minigráficos sem dado | decorativo | EST-28 |
| ProductForm | Subcategoria | Seleciona e não grava | decorativo | EST-14 |
| ProductForm | Embalagens de compra | Grava (apaga tudo e regrava, sem transação) | incompleto | EST-15, EST-28 |
| ProductForm | Alerta de defensivo | Aviso por palavra no nome; não gera regra | decorativo | EST-29 |
| MovementForm | Entrada / Saída / Transferência | Grava via `registrar_movimentacao_estoque`, um RPC por item | ok, não atômico entre itens | EST-28 |
| MovementForm | Motivo | Vai como texto dentro de `origem_destino`; padrão "Ajuste de Estoque" até na saída | com defeito | EST-16 |
| MovementForm | Centro de custo, máquina, talhão | Digitados e descartados | decorativo | EST-07 |
| MovementForm | Solicitante / Recebedor | Lista fixa "Operador Principal / Gerente da Fazenda" | decorativo | EST-07 |
| MovementForm | Destinação Bovinocultura (lote / animal) | Grava `lote_pecuario_id` / `animal_id`; o custo não chega a lugar nenhum | com defeito | EST-01 |
| MovementForm | Lote na entrada | Texto com sugestão dos lotes existentes | ok | EST-06 |
| MovementForm | Lote na saída / transferência | Seletor "Automático" ou lote; não confere saldo do lote; transferência automática perde lote no destino | com defeito | EST-02, EST-03 |
| MovementForm | Receituário agronômico | Obrigatório na saída de NCM 3808; grava como texto na origem | incompleto | EST-29 |
| Movimentações `/estoque/movimentacao` | TRANSFERIR / SAÍDA / ENTRADA | Abrem o MovementForm | ok | — |
| Movimentações | Abas Log / Análise de Fluxo | Mesma tabela nas duas | decorativo | EST-13 |
| Movimentações | Filtros avançados | Tipo, período e valor não filtram a lista | com defeito | EST-13 |
| Movimentações | Exportar | Com filtro de tipo sai vazio (`tipo = 'in'`) | com defeito | EST-13 |
| Movimentações | Indicador "Transferências" | Sempre vazio (o razão grava SAIDA + ENTRADA) | com defeito | EST-13 |
| Movimentações | Detalhes | Três linhas montadas na tela ("Vinculado", "OK") | decorativo | EST-13 |
| Movimentações | Estornar | Contra-lançamento via `estornar_movimentacao`; aparece para saída de abastecimento, protocolo reprodutivo e ajuste de inventário | com defeito | EST-04 |
| Depósitos `/estoque/deposito` | NOVO / Editar | Valida nome, duplicidade, capacidade, responsável técnico | ok | EST-24 |
| Depósitos | Excluir | Soft delete; servidor recusa com saldo | ok | — |
| Depósitos | Abas por tipo, lista/cards, filtros, exportar | Filtro na tela | ok | — |
| Depósitos | Ver detalhes (modal) | Saldo por produto e extrato; sem lote, validade nem exportação | incompleto | EST-24 |
| Depósitos | Página `/estoque/deposito/:id` | Nenhum link leva até ela; ocupação soma unidades diferentes | com defeito | EST-24 |
| Inventário `/estoque/inventario` | NOVO INVENTÁRIO (AuditForm) | Cria com depósito, escopo, contagem cega, trava do depósito | ok | — |
| Inventário | Executar contagem | Contagem por lote, salvar parcial, item extra, revisão das divergências | ok, com lacunas | EST-10, EST-21 |
| Inventário | Finalizar e aplicar ajustes | `execute_audit_count`: ajusta o estoque na hora, sem aprovação | incompleto | EST-10 |
| Inventário | Detalhes | Lista esperado × encontrado, sem lote nem valor | incompleto | EST-21 |
| Inventário | Editar / Excluir | Só em aberto (na tela) | ok | EST-21 |
| Inventário | Abas, filtros, exportar | Filtro na tela | ok | — |
| NCM (em Admin > Configurações de módulo) | Cadastro de NCM | CRUD em `estoque_ncms` | n/v | — |

### Compras

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| Painel `/compras/dashboard` | IA COPILOT, NOVA REQUISIÇÃO, VER TODAS, Relatório BI, Auditoria NF | Botões sem `onClick` | decorativo | COM-12 |
| Painel | "Saving Acumulado" | Maior menos menor preço unitário de cada mapa, sem quantidade, sem frete, com mapas abertos | com defeito | COM-12 |
| Painel | Minigráficos | Valores fabricados (45% … 100% do total) | decorativo | COM-12 |
| Painel | "Agilidade de Fluxo", "Acuracidade Orç." | Sempre "---" | decorativo | COM-12 |
| Painel | Funil, top fornecedores, requisições recentes | Dados reais (últimos 500) | ok | — |
| Solicitações `/compras/solicitacao` | NOVA SOLICITAÇÃO | Grava título, solicitante (texto), centro de custo, itens, data limite | ok, com campos fictícios | COM-04, COM-20 |
| Solicitações | "Empresa / Unidade" e "Safra / Projeto" | Selecionados e não gravados; safra é lista fixa | decorativo | COM-20 |
| Solicitações | Aprovar / Recusar | Exige `approve` (tela e servidor); recusa pede motivo | ok | COM-02 |
| Solicitações | Editar / Excluir | Permitidos também depois de aprovada | com defeito | COM-04 |
| Solicitações | Dossiê, abas, exportar | Reais | ok | — |
| Solicitações | Filtros avançados | — | n/v | — |
| Cotações `/compras/cotacao` | NOVA COTAÇÃO | Um produto por mapa; puxa só o 1º item da solicitação; lista também solicitação pendente | com defeito | COM-02, COM-03 |
| Cotações | Comparativo (matriz) | Compara por custo total (preço × quantidade + frete) | ok | COM-14 |
| Cotações | Contratar | Exige `approve`, barra fornecedor inativo/bloqueado, confirma | ok | COM-14 |
| Cotações | Gerar pedido | Abre o pedido preenchido | ok | — |
| Cotações | Editar / Excluir | Barra mapa encerrado e mapa com pedido | ok | — |
| Pedidos `/compras/pedido` | NOVA ORDEM | Grava cabeçalho, itens, frete; envia à fila de aprovação pela tela | com defeito | COM-01 |
| Pedidos | Editar | Permitido em pedido liberado, sem reaprovar | com defeito | COM-01 |
| Pedidos | Natureza da operação, condição, parcelas, conta, "Gerar Financeiro" | Não são gravados | decorativo | COM-05, COM-15 |
| Pedidos | Excluir | Exclusão física; não há "cancelar" | incompleto | COM-15 |
| Pedidos | Dossiê | Real (fila de aprovação e notas) | ok | — |
| Pedidos | Exportar | Só a lista; não há PDF do pedido | incompleto | COM-15 |
| Notas `/compras/nota` | LANÇAR NOTA | `rpc_registrar_nota_entrada`, atômica | ok | COM-05, COM-06, COM-07 |
| Notas | Importar XML | Lê cabeçalho, itens, frete, desconto, duplicatas, impostos; troca a unidade do XML sem converter; ignora lote/validade e destinatário | com defeito | COM-06, COM-16 |
| Notas | Vincular pedido | Traz o que falta receber | ok | COM-05 |
| Notas | Funrural | Calcula no servidor, 3 títulos | ok | COM-18 |
| Notas | Retenções de serviço | Reduzem o líquido; não geram títulos a recolher | incompleto | COM-17 |
| Notas | Conta de origem | Selecionada e descartada | decorativo | COM-17 |
| Notas | Editar | Só série, emissão, chave, modelo, observação | ok | — |
| Notas | Excluir | `rpc_excluir_nota_entrada`: estorna estoque, remove parcelas, reabre pedido | ok | COM-08, COM-09 |
| Notas | Botão DIVERGÊNCIAS / AUDITORIA ATIVA | Liga um estado que ninguém lê | decorativo | COM-21 |
| Notas | Aba "Fiscal" | Mesma tabela | decorativo | COM-21 |
| Notas | Dossiê | Três linhas fixas ("Mercadoria conferida e lote gerado") | decorativo | COM-21 |
| Notas | Modal "Reforma" | Parâmetros de crédito | n/v | — |
| Fornecedores `/compras/fornecedores` | NOVO / Editar | Valida CPF/CNPJ, consulta CNPJ e CEP, dados bancários, produtor rural | ok | COM-13 |
| Fornecedores | Inativar / Bloquear / Reativar | Com motivo | ok | — |
| Fornecedores | Excluir | `rpc_excluir_parceiro` recusa com histórico | ok | — |
| Fornecedores | Nota (estrelas) e "Rating médio" | `3 + gasto / 100.000`, teto 5 | decorativo | COM-13 |
| Fornecedores | MAPA | Coordenadas inventadas (capital do estado + deslocamento) | decorativo | COM-13 |
| Fornecedores | Dossiê, exportar | Reais | ok | — |
| Análise de preço | `PriceAnalysis.tsx` | Sem rota, sem menu, consulta colunas inexistentes | com defeito | COM-10 |

---

## Achados — Estoque

### EST-01 — Margem do romaneio: custo de nutrição é sempre zero

- **Severidade:** P0
- **Tipo:** integração
- **Onde:** função viva `margem_romaneio` (origem `supabase/migrations/20261212160000_margem_romaneio_completa.sql:49-56`); função viva `apply_nutrition_feed`; função viva `registrar_movimentacao_estoque`; `src/components/Forms/MovementForm.tsx:602-683`; `src/lib/movimentacaoEstoque.ts:56-63`.
- **Hoje:** a margem calcula `custo_nutricao` como `SUM(m.custo_total)` das linhas de `movimentacoes_estoque` com `m.lote_pecuario_id = a.lote_id` e `tipo = 'SAIDA'`. Conferido no banco: (a) `apply_nutrition_feed` insere a saída do trato sem `lote_pecuario_id` e sem `custo_total` — o custo do trato vai para `custos_animal.valor_total_aplicado`; (b) `registrar_movimentacao_estoque` é a única função que grava `lote_pecuario_id`, e não grava `custo_total`; (c) `custo_total` é coluna comum, não é gerada; (d) hoje há 0 linhas com `lote_pecuario_id` e 133 de 137 saídas com `custo_total` nulo. A tela ainda promete "Apropriação automática ativada para Lote (Rateio)".
- **Na fazenda:** em confinamento e semiconfinamento a alimentação é a maior parcela do custo depois da compra do animal. Uma margem que não desconta a ração mostra lucro onde pode haver prejuízo, e é com esse número que se decide vender ou segurar o lote.
- **Correção:**
  1. Migration nova. Em `margem_romaneio`, trocar o bloco "Nutrição" por duas parcelas somadas: (i) trato: `SELECT COALESCE(SUM(ca.valor_total_aplicado), 0) FROM custos_animal ca WHERE ca.animal_id = a.id AND ca.tenant_id = <tenant>`; (ii) consumo apropriado pela saída manual: para o animal, `SUM(m.quantidade * COALESCE(m.custo_unitario, 0))` das saídas com `m.animal_id = a.id`; para o lote, a mesma soma com `m.lote_pecuario_id = a.lote_id AND m.animal_id IS NULL` dividida pelas cabeças do lote (mesmo divisor que a sanidade usa na função). Em (ii) excluir linhas cuja `observacao` começa com `estorno_de:` e linhas que têm estorno (`EXISTS ... observacao = 'estorno_de:' || m.id`).
  2. Conferir antes se o estorno do trato apaga `custos_animal` (a memória do projeto diz que `estornar_trato` apaga os registros); se não apagar, filtrar pelos tratos não estornados.
  3. Em `fn_movimentacao_prepara`, ao final: `NEW.custo_total := round(NEW.quantidade * COALESCE(NEW.custo_unitario, 0), 2);` para as linhas novas. Não tentar corrigir as antigas (razão imutável): todo leitor deve usar `quantidade * custo_unitario`.
  4. Em `MovementForm.tsx`, manter o texto "Apropriação automática" só depois do passo 1 aplicado.
- **Critério de aceite:** lote com 10 animais, 2 tratos que somam R$ 500 e uma saída manual de sal de R$ 100 apropriada ao lote → romaneio com os 10 animais mostra `custo_nutricao = 600`. Estornar a saída manual → 500. Estornar um trato de R$ 200 → 300.
- **Esforço:** M — **Confiança:** confirmada no código (função viva e contagem no banco). O efeito na tela do romaneio pertence ao bloco de Vendas/Bovinocultura; alinhar com o relatório daquele bloco.

### EST-02 — Transferência sem lote escolhido chega ao destino sem lote e sem validade

- **Severidade:** P0
- **Tipo:** regra de negócio
- **Onde:** função viva `registrar_movimentacao_estoque`, ramo `TRANSFERENCIA`; `src/components/Forms/ConsumptionCartSaldo.tsx:122-155` (opção "Automático"); `src/lib/movimentacaoEstoque.ts:54-55`.
- **Hoje:** as duas pernas da transferência usam `payload->>'lote'` e `payload->>'data_validade'`. Quando o usuário deixa "Automático" (o padrão), a SAIDA sai sem lote (o FEFO é só simulado na leitura) e a ENTRADA no destino entra sem lote e sem validade. A partir daí o destino não tem validade para aquele saldo, o indicador de vencimento não o enxerga e o bloqueio de vencido não atua. O gatilho `fn_movimentacao_bloqueia_vencido` isenta `transfer_id:`.
- **Na fazenda:** o caso típico é mandar vacina ou medicamento da farmácia da sede para a farmácia do retiro. É exatamente no retiro, longe do controle, que a validade mais importa. Aplicar produto vencido é falha sanitária e, em vacina, perda de imunização do lote inteiro.
- **Correção:** migration nova, recriando `registrar_movimentacao_estoque` só no ramo de transferência:
  1. Se `payload->>'lote'` veio preenchido: validar o saldo do lote (ver EST-03) e manter o comportamento atual.
  2. Se veio vazio: inserir a SAIDA sem lote (como hoje), guardar o id, chamar `fn_consumo_por_lote(v_tenant_id, v_movimentacao_id)` e inserir **uma ENTRADA por parte devolvida** no destino, com `lote` e `data_validade` da parte e o mesmo `transfer_id:`. O que a simulação não atribuir a lote entra sem lote (mesma regra que `estornar_movimentacao` já usa, linhas "Saída sem lote informado").
  3. Retornar no JSON a lista de ids das entradas (`movimentacoes_entrada_ids`).
  4. `estornar_movimentacao` já estorna todas as linhas com a mesma `transfer_id:`; conferir no ensaio que estorna as N entradas.
- **Critério de aceite:** depósito A com lote L1 (validade 31/01, 10 un) e L2 (validade 30/06, 10 un). Transferir 15 un para B em "Automático". Em B: L1 com 10 un e validade 31/01, L2 com 5 un e validade 30/06 (`get_lotes_estoque`). Estornar a transferência: A volta a 10 + 10, B zera.
- **Esforço:** M — **Confiança:** confirmada no código (função viva); o efeito no destino precisa de um teste ao vivo de confirmação.

### EST-03 — Saída com lote informado aceita quantidade acima do saldo do lote

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** função viva `fn_simula_lotes` (linha `v_qtds[v_idx] := GREATEST(v_qtds[v_idx] - r.qtd, 0)`); gatilhos `fn_check_negative_stock` e `fn_movimentacao_saldo_retroativo` (conferem só produto + depósito); `ConsumptionCartSaldo.tsx:58-80` (aviso compara com o saldo do depósito).
- **Hoje:** com L1 = 10 e L2 = 10, uma saída de 15 marcada como L1 passa (o depósito tem 20). A simulação zera L1 e mantém L2 = 10: a soma dos lotes (10) deixa de bater com o saldo do depósito (5).
- **Na fazenda:** o saldo por lote é o que sustenta FEFO, vencimentos e inventário por lote. Depois do primeiro lançamento assim, a contagem por lote acusa divergência que não existe e o FEFO oferece estoque que já saiu.
- **Correção:**
  1. Migration: em `fn_movimentacao_bloqueia_vencido`, no trecho "Lote informado e conhecido", antes de olhar a validade: `IF NEW.quantidade > v_qtd_lote + 0.0001 THEN RAISE EXCEPTION 'SALDO_LOTE: o lote "%" tem % e a saída pede %. Escolha outro lote ou deixe em automático.', v_lote, v_qtd_lote::float8::text, NEW.quantidade::float8::text; END IF;`. Atenção: a função sai cedo para estorno, transferência e inventário; a checagem de saldo do lote deve valer também para `transfer_id:` — mover a checagem para um gatilho próprio `trg_02b_saldo_do_lote` (BEFORE INSERT, só SAIDA/CONSUMO com lote, isentando `estorno_de:` e `origem = 'INVENTARIO'`).
  2. `src/lib/estoqueErros.ts`: traduzir `SALDO_LOTE`.
  3. `SeletorLoteSaida`: receber `quantidade` e pintar de vermelho a opção escolhida quando a quantidade passar do saldo do lote.
- **Critério de aceite:** saída de 15 no lote L1 (saldo 10) é recusada com a mensagem; saída de 10 passa; saída de 15 em "Automático" passa e consome L1 e 5 de L2.
- **Esforço:** P — **Confiança:** confirmada no código.

### EST-04 — Estorno direto, pela tela de Movimentações, de saídas que pertencem a outro documento

- **Severidade:** P1
- **Tipo:** integração
- **Onde:** `src/pages/Inventory/MovementManagement.tsx:902-917`; função viva `estornar_movimentacao`; `supabase/migrations/20261211140000_frota_pecas_da_os_com_baixa_de_estoque.sql:250-276` (única proteção no servidor, só para peça de OS).
- **Hoje:** o botão "Estornar" some apenas quando `origem_destino` contém `[REF:`, `Nota Fiscal`, `Manejo` ou `Trato`. Os textos gravados pelos outros módulos incluem `Abastecimento: …`, `Protocolo Reprodutivo: …`, `Manutenção: …` e ajuste de inventário (origem nula). Só a peça de OS é barrada no servidor. Para os demais, o estorno devolve o estoque e o documento de origem continua existindo: o abastecimento segue contando litros e custo na máquina, o protocolo reprodutivo segue com custo, o inventário segue "concluído" com a divergência registrada. Pela API (`rpc estornar_movimentacao`), quem tem `logistica delete` estorna também a entrada de uma nota e a saída de um manejo.
- **Na fazenda:** estoque e documento precisam andar juntos. Diesel devolvido ao tanque com o abastecimento ainda lançado dobra o consumo da máquina; estornar a entrada de uma nota deixa contas a pagar sem mercadoria.
- **Correção:**
  1. Migration: generalizar o gatilho da Frota. Nova função `fn_estorno_so_pelo_documento()` BEFORE INSERT `WHEN (NEW.observacao LIKE 'estorno_de:%')`: localizar a linha original; se `COALESCE(current_setting('tauze.estorno_pelo_documento', true), '') <> '1'` e a original for de documento, `RAISE EXCEPTION 'ESTORNO_PELO_DOCUMENTO: este lançamento veio de <origem>. Desfaça pelo documento de origem.'`. "De documento" = `origem IN ('COMPRA', 'INVENTARIO')` ou `observacao ~ '^(abastecimento_id|manutencao_item|trato_id):'` ou `origem_destino ~* '^(Nota Fiscal|Manejo|Trato|Protocolo Reprodutivo|Abastecimento|Manutenção|Venda)'`.
  2. Em cada função que estorna pelo documento, chamar `PERFORM set_config('tauze.estorno_pelo_documento', '1', true);` antes do estorno. Localizar com busca por `estornar_movimentac` em `supabase/migrations` (ao menos: `rpc_excluir_nota_entrada`, `excluir_abastecimento`, `estornar_trato`, `rpc_delete_health_event`, `reproducao_estornar_produtos`, `cancelar_nota_saida`, e as da Frota que já fazem).
  3. Tela: substituir o filtro por texto por uma função `podeEstornarPelaTela(mov)` em `src/lib/estoqueDeposito.ts` com a mesma regra do item 1, e mostrar no lugar do botão um rótulo "Desfazer em <módulo>".
  4. `estoqueErros.ts`: traduzir `ESTORNO_PELO_DOCUMENTO`.
- **Critério de aceite:** saída de abastecimento interno: sem botão de estorno em Movimentações e RPC direto recusado; excluir o abastecimento na Frota devolve o estoque. Mesma prova para nota de entrada e protocolo reprodutivo. Lançamento manual continua estornável.
- **Esforço:** M — **Confiança:** confirmada no código (filtro da tela e ausência de guarda no servidor). O estrago exato em cada módulo precisa de teste ao vivo.

### EST-05 — Entrada manual aceita custo zero e dilui o custo médio

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** `src/lib/movimentacaoEstoque.ts:50`; `src/components/Forms/ConsumptionCart.tsx:340` (linha nasce com `valor_unitario: 0`); função viva `registrar_movimentacao_estoque` (ENTRADA usa `COALESCE(custo_unitario, 0)`); função viva `rebuild_kardex_fn`.
- **Hoje:** nenhum ponto valida o valor unitário da entrada manual. Há 4 entradas a custo zero no banco hoje (fora estorno e inventário). O cadastro do produto já exige custo no estoque inicial; a entrada manual não.
- **Na fazenda:** 1.000 kg a R$ 2,00 + 1.000 kg "compra sem NF" a R$ 0 = custo médio R$ 1,00. Todo trato e manejo dali em diante sai pela metade do custo, e o custo do lote fica subavaliado sem ninguém perceber.
- **Correção:**
  1. `montarPayloadsMovimentacao`: em ENTRADA, se `valor_unitario` não for maior que zero e o motivo não começar com "Doação", devolver erro "Item N: informe o valor unitário da entrada."
  2. `ConsumptionCart` (modo entrada): ao escolher o produto, preencher `valor_unitario` com `custo_medio` e, se zero, com `custo_ultima_compra` ou `custo_padrao` (já vêm na consulta, linha 275).
  3. Servidor: em `registrar_movimentacao_estoque`, ENTRADA com custo 0: se a origem começar com "Doação", usar o custo médio atual do depósito (e, se zero, o do produto); nos demais casos `RAISE EXCEPTION 'CUSTO_OBRIGATORIO: informe o valor unitário da entrada.'`. Não aplicar a transferência, estorno, inventário nem à nota fiscal (que tem regra própria e aceita bonificação).
  4. `estoqueErros.ts`: traduzir `CUSTO_OBRIGATORIO`.
- **Critério de aceite:** entrada "Compra sem NF" com valor 0 é recusada na tela e no RPC; entrada "Doação" com valor 0 entra pelo custo médio e o custo médio do depósito não muda.
- **Esforço:** P — **Confiança:** confirmada no código.

### EST-06 — "Controla lote" não tem campo no cadastro e não vale na entrada manual

- **Severidade:** P1
- **Tipo:** lacuna funcional
- **Onde:** coluna `produtos.controla_lote` (existe no banco); `src/components/Forms/ProductForm.tsx` (nenhuma ocorrência); `src/pages/Inventory/InventoryManagement.tsx:336-372` (não grava); `src/components/Forms/InsumoEntryTable.tsx:104,959` (só lê); função viva `rpc_registrar_nota_entrada` (exige lote); função viva `registrar_movimentacao_estoque` e gatilhos (não exigem).
- **Hoje:** a regra "produto com controle de lote exige lote na nota" existe, mas o usuário não consegue ligar o controle: 5 produtos no banco têm o campo verdadeiro, todos por SQL. Mesmo ligado, a entrada manual e o estoque inicial aceitam sem lote e sem validade.
- **Na fazenda:** vacina, medicamento, sêmen, defensivo e ração medicada exigem lote e validade (rastreabilidade, carência, recolhimento de lote). Sem o campo no cadastro a regra não existe na prática.
- **Correção:**
  1. `ProductForm.tsx`, seção "Controle de Estoque": caixa "Controla lote e validade". Ao escolher categoria cujo nome contenha Medicamento, Vacina, Sêmen, Defensivo ou Hormônio, sugerir marcada (o usuário pode desmarcar). Com histórico de movimentação, permitir ligar e não permitir desligar.
  2. `InventoryManagement.tsx`: incluir `controla_lote: data.tipo === 'servico' ? false : !!data.controla_lote` em `campos` e na lista de campos preservados quando `cadastroCompleto` é falso.
  3. Servidor, migration: em `fn_movimentacao_prepara`, para ENTRADA de produto com `controla_lote`: exigir `lote` e `data_validade` (`RAISE 'LOTE_OBRIGATORIO: informe lote e validade de "<produto>".'`). Isentar `estorno_de:`, `transfer_id:` e `origem = 'INVENTARIO'`. Em `rpc_registrar_nota_entrada`, exigir também a validade quando `controla_lote`.
  4. `ProductForm` (estoque inicial) e `ConsumptionCart` (entrada): marcar lote e validade como obrigatórios quando o produto controla lote.
- **Critério de aceite:** marcar "controla lote" numa vacina; entrada manual sem lote é recusada com mensagem clara; nota sem validade é recusada; produto sem a marca segue entrando sem lote.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-07 — Centro de custo, máquina e talhão da saída são descartados; responsável é lista fictícia

- **Severidade:** P1
- **Tipo:** integração
- **Onde:** `src/components/Forms/MovementForm.tsx:533-600` (centro de custo e subcentro), `:689-705` (responsável com `usuario_1` / `usuario_2`); `src/lib/movimentacaoEstoque.ts:43-66` (payload sem esses campos); tabela `movimentacoes_estoque` (sem colunas de centro de custo, máquina, pasto ou motivo).
- **Hoje:** o usuário escolhe "Frota" e digita "Trator John Deere 1", ou "Lavoura" e o talhão. Nada disso é enviado. O responsável oferece duas opções fixas e grava o texto `usuario_1`.
- **Na fazenda:** consumo por centro de custo é a razão de ser da requisição de almoxarifado: óleo e filtro por máquina, sal e arame por pasto, adubo por talhão. Sem isso o custo por hora da máquina e o custo do pasto ficam só com o que passou pela Frota ou pelo financeiro.
- **Correção:**
  1. Migration: em `movimentacoes_estoque`, adicionar `motivo text`, `centro_custo text`, `maquina_id uuid REFERENCES maquinas(id)`, `pasto_id uuid REFERENCES pastos(id)` (conferir o nome real da tabela de pastos), `retirado_por text`, `usuario_id uuid DEFAULT auth.uid()`. `registrar_movimentacao_estoque` passa a gravá-los a partir do payload.
  2. `MovementForm`: centro de custo "Frota" → seletor de máquinas da fazenda (tabela `maquinas`); "Bovinocultura" → já existe (lote/animal); acrescentar "Pasto" com seletor de pastos; "Lavoura" e "Infraestrutura" seguem como texto em `centro_custo`. Tornar o centro de custo obrigatório quando o motivo for "Consumo Interno".
  3. Responsável: gravar o usuário logado em `usuario_id` e trocar o seletor por um campo de texto "Retirado por" (obrigatório na saída).
  4. `movimentacaoEstoque.ts`: enviar os campos novos.
  5. Relatório "Consumo por centro de custo" (aba nova em Movimentações, no lugar da "Análise de Fluxo"): período, agrupado por centro de custo / máquina / pasto / lote, valor = `quantidade × custo_unitario`, sem estornos, com exportação.
  6. Frota: incluir as saídas com `maquina_id` no custo por hora da máquina (visão criada em `20261211170000_frota_custo_por_hora_da_maquina.sql`), sem duplicar as peças de OS (essas têm `observacao LIKE 'manutencao_item:%'`).
- **Critério de aceite:** saída de 20 L de óleo com centro de custo Frota e a máquina X aparece no relatório por máquina e no custo por hora de X; saída sem centro de custo em "Consumo Interno" é recusada.
- **Esforço:** G — **Confiança:** confirmada no código.

### EST-08 — Lista de Insumos: abas e filtros não filtram; serviço cadastrado desaparece

- **Severidade:** P1
- **Tipo:** defeito
- **Onde:** `src/pages/Inventory/InventoryManagement.tsx:170-205` (consulta), `:1268-1287` (abas), `:627-647` (filtros só na exportação); `src/pages/Inventory/components/InventoryFilterModal.tsx:68-76` (limpar filtros).
- **Hoje:**
  - A consulta tem `.neq('tipo', 'servico')` fixo: a aba "Serviços" nunca lista nada e um serviço criado em "NOVO ITEM" some da tela (não dá para editar nem excluir).
  - A aba "Insumos" aplica `.eq('categorias_sistema.nome', 'Insumos')` sobre a tabela embutida sem `!inner`: o PostgREST não filtra os produtos, só anula a categoria embutida, e todos passam a aparecer como "Geral".
  - Os filtros avançados (categorias, status, faixa de saldo e de custo) não entram na consulta nem na `queryKey`; só a exportação os usa.
  - "Limpar filtros" grava o objeto sem a chave `categoria` e com `maxPrice: 10000`: a exportação seguinte compara `p.categoria === undefined` e devolve "Nenhum insumo para exportar".
- **Na fazenda:** quem tem 300 itens precisa filtrar por categoria e por "abaixo do mínimo" para fazer o pedido da semana. Hoje só a busca por nome funciona.
- **Correção:**
  1. Abas: trocar `filterValues.categoria` por um estado `tipoAba: 'all' | 'produto' | 'servico'`. Na consulta: sem `.neq`; `tipoAba === 'produto'` → `.eq('tipo', 'produto')`; `'servico'` → `.eq('tipo', 'servico')`.
  2. Categorias: buscar os ids das categorias marcadas e aplicar `.in('categoria_id', ids)` no produto (não filtrar pela tabela embutida).
  3. Status e faixas: o saldo exibido é o da fazenda, então o filtro por saldo não cabe no PostgREST. Criar a RPC `listar_insumos(p_tenant_id, p_fazenda_id, p_busca, p_tipo, p_categoria_ids uuid[], p_status, p_saldo_min, p_saldo_max, p_custo_min, p_custo_max, p_limite, p_deslocamento)` devolvendo linhas + total, com saldo da fazenda calculado em `saldos_estoque × depositos`; usar a mesma RPC na exportação.
  4. Incluir todos os filtros na `queryKey` e voltar para a página 1 quando mudarem.
  5. `InventoryFilterModal`: "limpar" deve devolver o objeto completo inicial (`categoria: 'all'`, `maxPrice: 1000000`).
  6. Busca: incluir EAN e marca.
- **Critério de aceite:** criar um serviço e encontrá-lo na aba "Serviços"; filtrar "Medicamentos" + "Crítico" e ver só medicamentos abaixo do mínimo, com a contagem e a paginação coerentes; exportar depois de limpar os filtros traz todos.
- **Esforço:** M — **Confiança:** confirmada no código (o comportamento do filtro embutido sem `!inner` é do PostgREST; vale um teste ao vivo de confirmação).

### EST-09 — Não existe tela de lotes e vencimentos

- **Severidade:** P1
- **Tipo:** lacuna funcional
- **Onde:** `src/pages/Inventory/InventoryDashboard.tsx:279-291` e `InventoryManagement.tsx:917-933` (só a contagem); `get_lotes_estoque` é chamada apenas em `ConsumptionCartSaldo.tsx:31` e `AuditExecutionModal.tsx:127`.
- **Hoje:** o indicador diz "3 itens — 1 com lote vencido" e não há como ver quais são, em que depósito, quanto e quando vencem.
- **Na fazenda:** a rotina mensal da farmácia é olhar o que vence nos próximos 30, 60 e 90 dias, usar primeiro, remanejar entre retiros e dar baixa do vencido com registro.
- **Correção:**
  1. Nova aba "Lotes e validades" em Insumos (ou rota `/estoque/lotes` em `EstoqueRoutes.tsx` + item no menu). Dados: `get_lotes_estoque(p_tenant_id, p_fazenda_id, null)` cruzado com `produtos` e `depositos`.
  2. Colunas: produto, depósito, lote, validade, dias para vencer, quantidade, valor (quantidade × custo médio do depósito). Faixas com filtro: vencido, até 30, 31–60, 61–90, acima de 90, sem validade.
  3. Ação por linha (só com `logistica write`): "Dar baixa por vencimento" → abre o MovementForm em saída com produto, depósito, lote e motivo "Vencimento" preenchidos. Ação "Transferir".
  4. Exportação CSV/XLSX/PDF.
  5. Os cards de vencimento do Painel e de Insumos passam a navegar para essa aba já filtrada.
- **Critério de aceite:** com um lote vencido e um vencendo em 20 dias, a aba lista os dois nas faixas certas; a baixa por vencimento zera o lote e ele sai da lista.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-10 — Inventário: ajuste sem aprovação nem motivo, e saldo do sistema apurado só na finalização

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** função viva `execute_audit_count`; `src/components/Modals/AuditExecutionModal.tsx:392-452`; `src/pages/Inventory/AuditManagement.tsx:306-327`.
- **Hoje:**
  - Quem conta finaliza e o estoque é ajustado na hora (`ajuste_automatico`), exigindo só `logistica write`. Não há aprovação, limite de valor nem motivo por item.
  - Se `ajuste_automatico` for falso, o inventário é concluído como "conferência" e não existe ação posterior para aplicar os ajustes.
  - A quantidade do sistema é calculada na finalização (`fn_saldo_do_lote` no momento do clique), não quando a contagem foi feita. Com a trava do depósito desligada (é opcional), qualquer movimento entre a contagem e a finalização vira divergência falsa. O ajuste entra com data de hoje, não com a data do inventário.
- **Na fazenda:** ajuste de inventário é o lançamento mais sensível do almoxarifado: é por ele que sumiço vira "quebra". O mínimo é separar quem conta de quem aprova e guardar o motivo.
- **Correção:**
  1. Migration: `auditorias_estoque` ganha os status `counted` (contado, aguardando aprovação) e as colunas `aprovado_por uuid`, `aprovado_em timestamptz`, `motivo_aprovacao text`; `auditoria_itens` ganha `motivo text` e `contado_em timestamptz`.
  2. `execute_audit_count` passa a só gravar a contagem e o saldo do sistema e mover para `counted`. Nova função `aprovar_inventario(p_auditoria_id, p_tenant_id, p_motivo)` que exige `fn_pode_modulo('logistica', 'approve')`, recusa quando `auth.uid()` é quem finalizou a contagem se o cliente tiver mais de um usuário (mesmo critério de `fn_aprovacao_sem_autoaprovacao`), aplica os ajustes e conclui. Nova função `rejeitar_inventario` que devolve para `in_progress`.
  3. Parâmetro `tenants.settings.inventario_aprovacao_acima_de` (R$; padrão 0 = sempre aprovar). Se a soma de perdas + sobras for menor ou igual ao parâmetro, `execute_audit_count` conclui direto.
  4. Saldo do sistema: quando o inventário não trava o depósito, gravar em `salvar_contagem_parcial` o saldo do lote no momento em que o item é contado (`quantidade_sistema` + `contado_em`) e usar esse valor na conclusão. Recomendo mudar o padrão: `travar_deposito` verdadeiro e não editável quando `ajuste_automatico` é verdadeiro.
  5. Motivo por item divergente: campo obrigatório na revisão das divergências (lista: erro de lançamento, quebra, vencimento, furto ou extravio, sobra de medida, outro + texto).
  6. Tela: aba "Aguardando aprovação" em Inventário, com botões Aprovar e Devolver para quem tem `approve`.
- **Critério de aceite:** usuário A conta e finaliza: estoque não muda e o inventário fica "aguardando aprovação". Usuário B (com `approve`) aprova: estoque ajusta, cada item divergente tem motivo. A não consegue aprovar o próprio inventário.
- **Esforço:** G — **Confiança:** confirmada no código.

### EST-11 — Reposição pelo estoque: repõe só até o mínimo, compara saldo errado e o botão fica preso

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** função viva `generate_auto_purchase_request`; `src/pages/Inventory/InventoryManagement.tsx:149-152, 768-815, 1405-1446`; `src/hooks/usePersistentState.ts`.
- **Hoje:**
  - Quantidade pedida = mínimo − saldo. Quando a compra chega, o estoque volta exatamente ao mínimo e já está de novo no limite.
  - A tela mostra o botão com base no saldo da **fazenda**; a função compara o mínimo com o saldo da **empresa** inteira. Se outra fazenda tem estoque, o clique devolve "O estoque atual já atende o mínimo".
  - O estado "compra solicitada" é guardado em `usePersistentState` (sessão do navegador e rascunho na nuvem) e nunca é limpo: o botão continua verde depois que a compra chegou e o estoque caiu de novo.
  - Não há estoque máximo, ponto de pedido, prazo de entrega nem lote de compra no cadastro. O botão do Painel só navega, sem levar itens.
- **Na fazenda:** reposição se calcula por ponto de pedido (consumo diário × prazo de entrega + segurança) e se compra até o máximo, em múltiplos da embalagem. Mínimo por empresa não serve para fazendas a 200 km uma da outra.
- **Correção:**
  1. Migration: `produtos` ganha `estoque_maximo numeric`, `ponto_pedido numeric`, `prazo_reposicao_dias integer`, `lote_compra numeric`. Para mínimo por fazenda, tabela `produto_parametros_fazenda (tenant_id, fazenda_id, produto_id, estoque_minimo, ponto_pedido, estoque_maximo)` com RLS igual à de `produtos`; quando não houver linha, vale o do produto.
  2. `generate_auto_purchase_request`: saldo = soma de `saldos_estoque` dos depósitos de `p_fazenda_id`; gatilho = `COALESCE(ponto_pedido, estoque_minimo)`; quantidade = `COALESCE(estoque_maximo, 2 × estoque_minimo) − saldo − quantidade já pedida e não recebida` (pedidos `ordered`/`partial` da fazenda), arredondada para cima ao múltiplo de `lote_compra` quando houver.
  3. Tela: remover `requestedProducts`. O estado do botão vem do banco: consulta das solicitações `pending`/`approved` que contenham o produto.
  4. `ProductForm`: campos novos na seção de estoque, com validação `mínimo ≤ ponto de pedido ≤ máximo`.
  5. Painel: "SOLICITAR COMPRA" cria uma única solicitação com todos os itens críticos da fazenda (nova RPC `gerar_solicitacao_reposicao(p_tenant_id, p_fazenda_id)`); a função `gerar_solicitacao_compra_lote`, que hoje só devolve "sucesso" sem inserir nada, deve ser removida.
- **Critério de aceite:** mínimo 100, máximo 400, saldo da fazenda 60, saldo de outra fazenda 500 → a solicitação sai com 340. Depois de recebida a compra e de novo consumo abaixo do mínimo, o botão volta a ficar disponível.
- **Esforço:** G — **Confiança:** confirmada no código.

### EST-12 — Isolamento por fazenda e leitura por módulo existem só na tela

- **Severidade:** P1
- **Tipo:** SaaS
- **Onde:** políticas vivas (`pg_policies`) de `produtos`, `depositos`, `saldos_estoque`, `movimentacoes_estoque`, `auditorias_estoque`, `auditoria_itens`, `produto_embalagens`: SELECT é `tenant_id = get_auth_tenant()`; INSERT/UPDATE exigem só `fn_pode_modulo('logistica', 'write')`; função viva `registrar_movimentacao_estoque` (SECURITY DEFINER, não confere a fazenda do depósito nem as fazendas do usuário).
- **Hoje:** o isolamento entre empresas está correto. Dentro da empresa: (a) qualquer usuário autenticado lê estoque, custos e movimentações pela API, mesmo sem `logistica read`; (b) um usuário restrito à fazenda A movimenta depósito da fazenda B chamando o RPC com o id do depósito; (c) o `fazenda_id` da movimentação vem do payload e pode não ser a fazenda do depósito, o que desalinha os indicadores por fazenda (o giro filtra por `m.fazenda_id`, o capital por `depositos.fazenda_id`).
- **Na fazenda:** grupo com várias fazendas e gerentes diferentes espera que o gerente de uma não mexa no almoxarifado da outra. Em SaaS, permissão que só existe no menu não é permissão.
- **Correção:**
  1. Função `fn_pode_fazenda(p_fazenda_id uuid) RETURNS boolean` (STABLE, SECURITY DEFINER): verdadeiro para SAAS_ADMIN e ADMIN, para `fazendas_permitidas` nulo ou vazio (sem restrição), ou quando a fazenda está na lista do perfil do usuário. Conferir o nome e o tipo reais da coluna em `profiles` antes de escrever.
  2. SELECT das tabelas acima: `tenant_id = get_auth_tenant() AND fn_pode_modulo('logistica', 'read') AND (fazenda_id IS NULL OR fn_pode_fazenda(fazenda_id))`. `produtos` é cadastro da empresa: só módulo, sem fazenda; e precisa aceitar leitura por quem tem `compras`, `comercial`, `bovinocultura` ou `frota` (os carrinhos de consumo leem produtos).
  3. `registrar_movimentacao_estoque`: ignorar o `fazenda_id` do payload e usar o do depósito (`SELECT fazenda_id FROM depositos`); exigir `fn_pode_fazenda` da origem e do destino. Mesma regra em `execute_audit_count`.
  4. Ensaiar com os três usuários do tenant QA antes de aplicar: a mudança de SELECT quebra telas se algum módulo ler estas tabelas sem a permissão correspondente.
- **Critério de aceite:** usuário restrito à fazenda A recebe lista vazia ao consultar depósitos de B pela API e erro ao movimentar depósito de B; usuário sem `logistica read` não lê `saldos_estoque`; Sanidade, Nutrição, Frota e Vendas continuam baixando estoque.
- **Esforço:** G — **Confiança:** confirmada no código (políticas vivas). O efeito colateral nas outras telas é suspeita e exige teste ao vivo.

### EST-13 — Movimentações: filtros, abas, indicador de transferências e exportação

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/pages/Inventory/MovementManagement.tsx:186-250` (consulta sem os filtros), `:417-470` (exportação), `:518-551` (detalhes), `:757-776` (abas); `src/pages/Inventory/components/MovementFilterModal.tsx:105-112`; função viva `get_inventory_kpis`.
- **Hoje:**
  - Tipo, período e faixa de valor do filtro avançado não entram na consulta da lista nem na `queryKey`.
  - A aba "Análise de Fluxo" mostra a mesma tabela do "Log".
  - O indicador "Transferências" conta `tipo IN ('TRANSFERENCIA', 'transfer')`; o razão só grava ENTRADA e SAIDA (transferência é identificada por `observacao LIKE 'transfer_id:%'`). O indicador fica sempre vazio e a coluna "Tipo" nunca mostra "Transf.".
  - Os indicadores contam linhas, não quantidade nem valor, e incluem estornos.
  - A exportação aplica `tipo = 'in' | 'out' | 'transfer'` (valores que o razão não grava): com filtro de tipo, sai vazia. Não exporta depósito, lote nem validade.
  - "Detalhes" monta três linhas fixas ("Vinculado", "OK").
  - A ordenação é só por `data_movimentacao`: lançamentos do mesmo dia trocam de página.
- **Na fazenda:** a pergunta diária é "o que saiu do almoxarifado esta semana, para onde e quanto custou". Sem filtro de período a tela não responde.
- **Correção:**
  1. Aplicar na consulta: período (`gte`/`lte` em `data_movimentacao`), tipo (`in` → `ENTRADA`; `out` → `SAIDA` e `CONSUMO`; `transfer` → `observacao like 'transfer_id:%'`), depósito e produto. Incluir na `queryKey`. Ordenar por `data_movimentacao desc, created_at desc`.
  2. Coluna "Tipo": derivar o rótulo com a mesma função usada no dossiê de Insumos (`InventoryManagement.tsx:836-857`): estorno, transferência enviada/recebida, ajuste de inventário, entrada, saída. Extrair para `src/lib/estoqueDeposito.ts`.
  3. `get_inventory_kpis`: receber período; transferências = `count(distinct observacao)` com `transfer_id:`; entradas e saídas em **valor** (`quantidade × custo_unitario`), sem estornos nem linhas estornadas, sem transferências.
  4. Exportação: mesmos filtros da lista; colunas Depósito, Lote, Validade, Motivo, Centro de custo.
  5. "Detalhes": mostrar depósito, lote, validade, custo, origem, usuário, data e hora do lançamento, e o vínculo de estorno ou de transferência.
  6. Aba "Análise de Fluxo": substituir pelo relatório de consumo por centro de custo (EST-07) ou remover.
- **Critério de aceite:** filtro "saídas de 01 a 07/12" mostra só as saídas do período, com total coerente; exportar traz as mesmas linhas; uma transferência aparece como "Transferência enviada" e "Transferência recebida" e soma 1 no indicador.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-14 — Cadastro do produto sem os campos de farmácia e de reposição; subcategoria é descartada

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** `src/components/Forms/ProductForm.tsx` (campos existentes: `:60-97`; subcategoria `:488-489`); `src/pages/Inventory/InventoryManagement.tsx:336-372` (sem `subcategoria_id`); colunas vivas de `produtos` (existe `subcategoria_id`; não existem princípio ativo, estoque máximo, código interno).
- **Hoje:** há carência de abate e de leite, NCM, EAN, marca, localização, peso por unidade e classificação fiscal. A subcategoria é escolhida e não gravada (0 produtos com subcategoria no banco). Não há: código interno, princípio ativo, classe terapêutica, via de aplicação, dose padrão, registro no MAPA, fabricante, temperatura de armazenagem, exigência de receita, estoque máximo e ponto de pedido (EST-11), controle de lote (EST-06). O identificador exibido é o início do UUID.
- **Na fazenda:** princípio ativo é o que permite rodízio de vermífugo e de carrapaticida e a busca por equivalente quando falta a marca. Registro no MAPA e exigência de receita são pedidos em auditoria e em protocolos de exportação.
- **Correção:**
  1. Migration: `produtos` ganha `codigo text` (único por tenant quando preenchido), `principio_ativo text`, `classe_terapeutica text`, `via_aplicacao text`, `dose_padrao numeric`, `dose_unidade text` (ex.: `ml/100 kg`, `ml/animal`), `registro_mapa text`, `fabricante text`, `armazenagem text` (ambiente / refrigerado 2–8 °C / congelado), `exige_receita boolean default false`.
  2. `ProductForm`: seção "Farmácia veterinária" visível quando a categoria for de medicamento, vacina, hormônio ou sêmen; gravar `subcategoria_id`.
  3. `InventoryManagement.tsx`: incluir os campos em `campos` e na lista preservada quando `cadastroCompleto` é falso; mostrar `codigo` no lugar do UUID; buscar também por princípio ativo.
  4. Sanidade: usar `dose_padrao` e `via_aplicacao` como sugestão no carrinho (hoje a via nasce "IM" fixo, `ConsumptionCart.tsx:336`).
- **Critério de aceite:** cadastrar ivermectina 1% com princípio ativo, dose 1 ml/50 kg, via SC e carência 35 dias; reabrir e ver tudo gravado; buscar "ivermectina" e achar todas as marcas.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-15 — Unidade de compra × unidade de consumo só funciona na nota e no pedido

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** `ProductForm.tsx:24-32` (unidades: un, kg, ton, L, ml, dose, saco) e `:920-995` (embalagens); `src/components/Forms/ConsumptionCart.tsx` (sem embalagem no modo movimentação); `src/components/Modals/AuditExecutionModal.tsx` (contagem só na unidade-base); `src/utils/unidades.ts`.
- **Hoje:** a embalagem (descrição + fator) converte na nota de entrada, no pedido e na cotação. Na entrada manual, na saída, na transferência e na contagem só existe a unidade-base. Não há unidade "frasco", "caixa", "balde", "galão", "m", "rolo". "dose" é unidade livre, sem relação com ml. O peso por unidade (`peso_unitario_kg`) atende o saco no trato.
- **Na fazenda:** o almoxarife conta "12 sacos e um aberto", "3 frascos de 50 ml e meio frasco", "2 tambores de 200 L". Obrigar a converter de cabeça para kg ou ml é a principal fonte de erro de contagem.
- **Correção:**
  1. `ConsumptionCart` (modo movimentação) e `AuditExecutionModal`: ao lado da quantidade, seletor "em: <unidade-base> | <embalagens do produto>"; a quantidade enviada é sempre `quantidade × fator`, e a tela mostra a conversão ("3 sacos = 75 kg").
  2. Contagem: permitir duas parcelas por item (embalagens fechadas + quantidade avulsa na unidade-base) e somar.
  3. `ProductForm`: validar embalagem com descrição e fator maior que zero; não permitir duas embalagens com a mesma descrição; impedir fator diferente de 1 com descrição igual à unidade-base.
  4. Salvar embalagens por diferença (inserir, atualizar, remover) em vez de apagar tudo e regravar (`InventoryManagement.tsx:485-503`): os ids são referenciados em `pedidos_compra.itens[].embalagem_id` e `solicitacoes_compra.itens[].embalagem_id`.
  5. Acrescentar as unidades `frasco`, `cx`, `gal`, `m`, `rolo`, `pc` à lista, espelhando em `fn_fator_unidade` (o comentário de `unidades.ts` exige que tela e servidor usem a mesma tabela).
- **Critério de aceite:** contar "12 sacos + 8 kg" de um produto em kg com embalagem saco = 25 → 308 kg contados; saída de "2 sacos" baixa 50 kg; editar o produto mantém os ids das embalagens.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-16 — Motivo da movimentação é texto solto e o padrão da saída é "Ajuste de Estoque"

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** `MovementForm.tsx:68` (padrão), `:333-341` (concatenação em `origem_destino`); função viva `fn_saida_e_descarte` (`^(vencimento|vencido|perda|descarte)`); função viva `get_inventory_dashboard_stats` (giro exclui `^(Perda|Quebra|Ajuste|Vencimento|Doação|Descarte)`).
- **Hoje:** o motivo é o início do texto de `origem_destino`, e duas regras do servidor dependem de casar esse texto: a baixa de vencido e o giro. O formulário nasce com "Ajuste de Estoque" inclusive na saída e na transferência (cujas listas nem têm essa opção para transferência). Uma saída de consumo lançada sem trocar o motivo fica fora do giro.
- **Na fazenda:** consumo, perda, vencimento, doação e ajuste têm tratamento gerencial diferente. Regra de negócio apoiada em texto digitável quebra na primeira variação.
- **Correção:**
  1. Coluna `motivo` (EST-07) com valores fechados: `COMPRA_SEM_NF`, `DOACAO`, `DEVOLUCAO`, `AJUSTE`, `CONSUMO`, `PERDA`, `VENCIMENTO`, `REMANEJAMENTO`, `ESTOQUE_INICIAL`. CHECK na coluna (aceitando nulo para o histórico).
  2. `fn_saida_e_descarte` e o giro passam a olhar `motivo` e mantêm o teste por texto só para linhas antigas (`motivo IS NULL`).
  3. `MovementForm`: padrão por tipo — saída "Consumo Interno", entrada "Compra sem NF", transferência "Remanejamento". Trocar o tipo redefine o motivo.
  4. `origem_destino` fica só com a observação livre.
- **Critério de aceite:** saída lançada sem tocar no motivo entra no giro; saída "Vencimento" consome o lote vencido; nenhuma regra muda para os lançamentos antigos.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-17 — Transferência entre fazendas não existe na tela e não há mercadoria em trânsito

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** `MovementForm.tsx:155-171` (depósitos filtrados pela fazenda ativa), `:372` ("entre depósitos da mesma unidade"); função viva `registrar_movimentacao_estoque` (já grava a fazenda do destino).
- **Hoje:** o servidor aceita destino em outra fazenda; a tela só lista depósitos da fazenda ativa. Saída e entrada nascem no mesmo instante, sem etapa de recebimento.
- **Na fazenda:** sede abastece retiros e outras fazendas do grupo. A carga viaja, pode chegar com falta, e quem recebe precisa confirmar.
- **Correção:**
  1. `MovementForm` (transferência): o seletor de destino lista os depósitos de todas as fazendas que o usuário pode acessar, agrupados por fazenda.
  2. Parâmetro `tenants.settings.transferencia_com_recebimento` (padrão: verdadeiro quando origem e destino são de fazendas diferentes). Nesse modo: tabela `transferencias_estoque (id, tenant_id, origem_deposito_id, destino_deposito_id, status 'EM_TRANSITO' | 'RECEBIDA' | 'CANCELADA', enviado_por, enviado_em, recebido_por, recebido_em, itens jsonb)`. O envio grava só a SAIDA; o recebimento (nova RPC `receber_transferencia(p_id, p_itens)`) grava as ENTRADAS com a quantidade conferida e lança a diferença como perda em trânsito na origem.
  3. Aba "Em trânsito" em Movimentações, com "Receber" para quem tem `logistica write` na fazenda de destino.
  4. Documento de transporte entre estabelecimentos (nota de remessa) fica fora: depende de emissão fiscal, que o sistema não tem.
- **Critério de aceite:** enviar 100 kg da fazenda A para a B: saldo de A cai, B não muda e a carga aparece "em trânsito"; receber 98 kg em B: B sobe 98 e A registra 2 kg de perda em trânsito.
- **Esforço:** G — **Confiança:** confirmada no código.

### EST-18 — Entrada com data retroativa é aceita sem aviso; período fechado depende só do financeiro

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** função viva `fn_movimentacao_prepara` (só barra entrada futura); função viva `rebuild_kardex_fn` (ordena por data); função viva `check_periodo_aberto_fn` (tabela `periodos_contabeis`); `src/lib/estoqueErros.ts:46-48`.
- **Hoje:** a saída retroativa é barrada quando deixaria saldo negativo em algum dia. A entrada retroativa passa sempre: o custo médio é recalculado desde aquela data, mas as saídas posteriores já têm o custo congelado. O valor do estoque (saldo × custo médio) deixa de fechar com entradas menos saídas. Só o fechamento contábil (`periodos_contabeis`, do financeiro) impede; não há fechamento de estoque próprio nem limite de dias. Estorno entra com a data de hoje.
- **Na fazenda:** lançar em dezembro uma nota de outubro é comum. O sistema precisa aceitar com controle, não em silêncio, e precisa impedir depois que o mês foi fechado e o custo dos lotes já foi apurado.
- **Correção:**
  1. Parâmetro `tenants.settings.estoque_dias_retroativos` (padrão 5). Em `fn_movimentacao_prepara`: lançamento manual com data anterior a hoje − N dias exige `fn_pode_modulo('logistica', 'approve')`; sem ela, `RAISE 'DATA_RETROATIVA: lançamentos com mais de N dias de atraso precisam de um aprovador.'`. Isentar estorno, inventário e nota fiscal (a nota tem data de entrada própria e segue só a regra do período fechado).
  2. Na tela, ao informar data anterior a hoje numa entrada, avisar: "As saídas já lançadas depois desta data mantêm o custo que tinham."
  3. Fechamento do estoque: reutilizar `periodos_contabeis` (já vale para `movimentacoes_estoque`) e oferecer em Estoque a consulta do último período fechado. Traduzir `PERIOD_CLOSED` com o mês e o ano na mensagem.
  4. Relatório de conciliação: por produto e depósito, valor das entradas − valor das saídas × valor do saldo, para o contador enxergar a diferença gerada por lançamentos retroativos.
- **Critério de aceite:** com o parâmetro em 5, entrada com 10 dias de atraso é recusada para o operador e aceita para o aprovador; lançamento em mês fechado é recusado com mensagem que cita o mês.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-19 — Parâmetros do estoque não têm tela

- **Severidade:** P2
- **Tipo:** SaaS
- **Onde:** funções vivas `fn_check_negative_stock`, `fn_movimentacao_saldo_retroativo` (`tenants.settings.allow_negative_stock`) e `fn_movimentacao_bloqueia_vencido` (`tenants.settings.permitir_consumo_vencido`); nenhuma ocorrência dessas chaves em `src/`.
- **Hoje:** permitir saldo negativo e permitir consumo de vencido só mudam por SQL. Nenhum cliente tem saldo negativo liberado hoje. Com saldo negativo liberado, a fórmula do custo médio em `rebuild_kardex_fn` (`(saldo × custo + qtd × custo_entrada) / novo_saldo`) produz custo distorcido quando o saldo anterior é negativo.
- **Na fazenda:** cada cliente decide essas regras na implantação. Depender do suporte para mudar um parâmetro não escala.
- **Correção:**
  1. Aba "Estoque" em Admin > Configurações de módulo (`src/pages/Admin/ModuleSettings.tsx`, onde já está a aba de NCM): saldo negativo (padrão não), consumo de vencido (padrão não), dias de alerta de vencimento (padrão 30), dias retroativos (EST-18), aprovação de inventário (EST-10), tolerâncias de recebimento (COM-05). Gravar por RPC `atualizar_parametros_estoque(p_settings jsonb)` que exige `admin_config write` e aceita só as chaves conhecidas.
  2. `rebuild_kardex_fn`: quando o saldo anterior for menor ou igual a zero, o custo médio passa a ser o custo da entrada.
- **Critério de aceite:** ligar "permitir saldo negativo" pela tela e conseguir uma saída acima do saldo; desligar e ser barrado; entrada de 100 a R$ 5 sobre saldo −20 resulta em custo médio R$ 5.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-20 — Painel do estoque: cada bloco usa um escopo diferente

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/pages/Inventory/InventoryDashboard.tsx:104-127` (indicadores sem depósito), `:148-186` (ABC e cobertura sem fazenda), `:188-222` (críticos sem depósito, limite 4); funções vivas `get_abc_curve`, `get_stock_coverage`, `get_inventory_dashboard_stats`.
- **Hoje:** com uma fazenda selecionada e "todos os depósitos", os indicadores são da fazenda, e a curva ABC e a cobertura são da empresa (as duas usam `produtos.estoque_atual` quando o depósito é nulo). Ao escolher um depósito, ABC e cobertura mudam e os indicadores e os críticos não. A ABC mostra só a classe A, 5 itens. A cobertura mostra 4 itens com até 15 dias e usa `CURRENT_DATE` (fuso do servidor).
- **Na fazenda:** um painel em que os blocos não falam do mesmo estoque induz a erro.
- **Correção:**
  1. `get_abc_curve`, `get_stock_coverage` e `get_inventory_dashboard_stats` recebem `p_fazenda_id` e `p_deposito_id`; o saldo vem sempre de `saldos_estoque × depositos` com esses filtros.
  2. ABC: devolver A, B e C (cortes 80% e 95% do valor acumulado), com contagem e valor por classe, e a lista completa numa tela de detalhe.
  3. Cobertura: devolver todos os itens com consumo, ordenados por dias; o painel mostra os 5 piores e um link para a lista. Usar a data de São Paulo.
  4. Itens críticos: filtrar por depósito quando escolhido e ligar ao botão de reposição (EST-11).
- **Critério de aceite:** fazenda A com um item que só existe na fazenda B: o item não aparece em nenhum bloco do painel de A.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-21 — Inventário: folha de contagem, lote novo, desempenho e proteção do concluído

- **Severidade:** P2
- **Tipo:** usabilidade
- **Onde:** `src/components/Modals/AuditExecutionModal.tsx:88-160` (carrega todos os lotes do tenant), `:300-325` (item extra só em "GERAL"); `src/pages/Inventory/AuditManagement.tsx:419-455` (detalhes); políticas vivas de `auditorias_estoque` (DELETE não olha o status).
- **Hoje:** a lista de contagem só traz itens com saldo maior que zero; o que estiver zerado entra como "item extra" sempre no lote "GERAL" (não dá para registrar um lote encontrado que o sistema não conhece). Para montar a lista, a tela chama `get_lotes_estoque` do tenant inteiro, que simula o razão de todos os produtos. Não há folha de contagem para imprimir nem leitura de código de barras. Os detalhes não mostram lote nem valor. Na tela, concluído não pode ser excluído; no servidor pode (quem tem `logistica delete` apaga o registro e os ajustes ficam no razão sem documento).
- **Correção:**
  1. Botão "Imprimir folha de contagem" (PDF): produto, código, localização, lote, validade, unidade e coluna em branco; com contagem cega, sem o saldo.
  2. Item extra: permitir informar lote e validade.
  3. Nova RPC `get_lotes_deposito(p_tenant_id, p_deposito_id)` que simula só os produtos com movimento naquele depósito; usar no modal e no carrinho (`ConsumptionCartSaldo.tsx:31` também pede a empresa inteira para um único produto).
  4. Detalhes: lote, validade, custo da divergência, motivo, quem contou e quem aprovou; exportação.
  5. Migration: gatilho BEFORE DELETE em `auditorias_estoque` recusando status `completed`.
  6. Campo de busca com leitura de código de barras (ver EST-25).
- **Critério de aceite:** imprimir a folha de um depósito com 3 lotes; registrar um lote novo achado na prateleira; tentar excluir inventário concluído pela API e ser barrado.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-22 — Perdas e quebras não têm relatório, aprovação nem reflexo no resultado

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** `MovementForm.tsx:431-437` (motivos "Perda / Quebra" e "Vencimento" como texto); função viva `execute_audit_count` (`custo_perdas` e `custo_sobras` ficam só no inventário).
- **Hoje:** a perda é uma saída comum com o motivo no texto. Não exige justificativa, anexo nem aprovação, não há relatório de perdas por período, produto ou depósito, e o valor não aparece em nenhum demonstrativo.
- **Na fazenda:** perda de ração por umidade, vacina vencida ou quebra de frasco é custo que o dono quer ver separado do consumo e com responsável.
- **Correção:**
  1. Com a coluna `motivo` (EST-16): saída com motivo PERDA ou VENCIMENTO exige observação com pelo menos 10 caracteres e aceita anexo (foto) — reutilizar o mecanismo de anexos dos títulos (`20261213140000_financeiro_anexos_dos_titulos.sql`).
  2. Parâmetro `tenants.settings.perda_aprovacao_acima_de` (R$, padrão 0 = sem aprovação). Acima do valor, a saída exige `logistica approve`.
  3. Relatório "Perdas e ajustes" em Estoque: período, motivo, produto, depósito, quantidade, valor (`quantidade × custo_unitario`), usuário; inclui as faltas e sobras de inventário.
  4. DRE gerencial: linha "Perdas de estoque" lendo esse relatório, se o DRE for por competência (alinhar com o bloco Financeiro).
- **Critério de aceite:** lançar perda de 50 kg sem observação e ser barrado; com observação, aparecer no relatório com o valor ao custo médio.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-23 — Falta a ficha do item com saldo acumulado e a posição de estoque em uma data

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** `InventoryManagement.tsx:817-879` (dossiê: 30 últimas linhas, sem saldo); `src/lib/estoqueDeposito.ts` (extrato do depósito, 500 linhas, sem saldo).
- **Hoje:** não há como ver, por produto e depósito, o extrato com saldo e custo médio após cada lançamento, nem a posição valorizada em uma data passada.
- **Na fazenda:** a ficha é o que se usa para achar onde a contagem divergiu. A posição em 31/12 é pedida pelo contador e pelo banco no crédito rural.
- **Correção:**
  1. RPC `get_kardex(p_tenant_id, p_produto_id, p_deposito_id, p_de, p_ate)`: linhas em ordem (`data_movimentacao, created_at`) com quantidade, custo, saldo acumulado e custo médio acumulado, usando a mesma regra de `rebuild_kardex_fn`; primeira linha = saldo anterior.
  2. RPC `get_posicao_estoque(p_tenant_id, p_fazenda_id, p_data)`: saldo e valor por produto e depósito até a data.
  3. Tela "Ficha do item" a partir do dossiê de Insumos e do detalhe do depósito, com exportação; relatório "Posição em data" com exportação.
- **Critério de aceite:** a última linha da ficha bate com `saldos_estoque`; a posição em uma data passada bate com a soma manual do razão até aquela data.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-24 — Depósito: detalhes sem lote, página sem acesso e troca de fazenda

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/pages/Inventory/WarehouseDetails.tsx:54-58, 101, 286-291`; `src/pages/Inventory/components/WarehouseStockModal.tsx`; `src/pages/Inventory/WarehouseManagement.tsx:212-224, 259-271, 366-369, 1672-1690`.
- **Hoje:**
  - A rota `/estoque/deposito/:id` existe, mas nenhum link leva a ela (a lista abre o modal).
  - Nessa página a "quantidade total" soma unidades diferentes e a ocupação divide essa soma pela capacidade — o mesmo erro que a lista corrigiu com `saldoNaUnidade`.
  - Modal e página mostram saldo por produto, sem lote e validade, e não exportam.
  - As consultas de fazendas e de unidades usam o `range` da paginação de depósitos: na página 2, a lista de fazendas do formulário vem deslocada.
  - A edição grava `fazenda_id` vindo do formulário: é possível mudar de fazenda um depósito com histórico, e os lançamentos antigos continuam com a fazenda anterior.
- **Correção:**
  1. Escolher um só: manter o modal e remover a rota e o arquivo `WarehouseDetails.tsx`, ou ligar o card à página. Recomendo a página (cabe lotes, extrato e ações) com `saldoNaUnidade`.
  2. Posição por lote e validade (EST-21, item 3) e exportação.
  3. Remover `.range()` das consultas auxiliares.
  4. Na edição, enviar `fazenda_id` só quando o depósito não tiver movimentação; no servidor, gatilho BEFORE UPDATE recusando a troca quando houver linhas no razão.
- **Critério de aceite:** abrir o detalhe de um depósito com 2 lotes e ver validade e quantidade de cada um; tentar trocar a fazenda de depósito com histórico e ser barrado.
- **Esforço:** M — **Confiança:** confirmada no código.

### EST-25 — Uso no campo: sem requisição de materiais, sem código de barras, sem modo offline

- **Severidade:** P2
- **Tipo:** usabilidade
- **Onde:** nenhuma ocorrência de leitor de código de barras em `src/` (`BarcodeDetector`, `zxing`, `html5-qrcode`, `getUserMedia`); `produtos.ean` existe e não é usado em busca nem em vínculo; `MovementForm` é um painel largo com carrinho em tabela; `src/hooks/useOfflineSync` não cobre estoque.
- **Hoje:** quem retira material precisa ter `logistica write` e lançar a saída completa. Não há pedido de retirada pelo celular para o almoxarife atender. O EAN é cadastrado e não serve para nada.
- **Na fazenda:** o vaqueiro ou o tratorista pede no curral ou na oficina, muitas vezes sem sinal. O almoxarife separa, confirma e a baixa acontece. Código de barras elimina erro de item na farmácia.
- **Correção:**
  1. Requisição de materiais: tabela `requisicoes_estoque (id, tenant_id, fazenda_id, solicitante_id, centro_custo, maquina_id, pasto_id, lote_pecuario_id, status 'ABERTA' | 'ATENDIDA' | 'PARCIAL' | 'RECUSADA', itens jsonb [{produto_id, quantidade, quantidade_atendida}], observacao)`; permissão nova `logistica_requisicao` (criar) separada de `logistica write` (atender). O atendimento gera as saídas por `registrar_movimentacao_estoque` com o centro de custo da requisição, tudo numa RPC.
  2. Tela de celular com uma coluna: buscar item (nome ou código de barras), quantidade em botões grandes, destino, enviar.
  3. Leitor: componente `LeitorCodigo` com `BarcodeDetector` e, onde não houver, biblioteca `@zxing/browser`; usar na busca de produto do carrinho, na contagem e na requisição; casar com `produtos.ean` e com `produto_embalagens` (acrescentar coluna `ean` na embalagem).
  4. Fila offline com chave de idempotência, no padrão de `operacao_idempotencia` (`20261213430000_idempotencia_reproducao_e_movimentacao.sql`): `registrar_movimentacao_estoque` aceita `payload.chave` e devolve o resultado guardado na segunda chamada.
- **Critério de aceite:** usuário só com `logistica_requisicao` cria uma requisição no celular; o almoxarife atende e o saldo baixa com o centro de custo; ler o código de barras de um frasco seleciona o produto; reenviar a mesma requisição offline não duplica a saída.
- **Esforço:** G — **Confiança:** confirmada no código.

### EST-26 — Limite de plano vale só no menu

- **Severidade:** P2
- **Tipo:** SaaS
- **Onde:** `src/utils/planModules.ts` (menu e guarda de rota); função viva `fn_pode_modulo` (só confere teste vencido).
- **Hoje:** se o plano do cliente não inclui Estoque ou Compras, o menu some, mas o servidor aceita as mesmas chamadas. Não há limite de quantidade por plano neste bloco (depósitos, itens, notas por mês).
- **Correção:**
  1. Em `fn_pode_modulo`, depois da checagem de teste: ler os módulos do plano do tenant (mesma fonte que o front usa) e devolver falso para ações diferentes de `read` quando o módulo-pai não estiver no plano. Mapear a chave da permissão para o nome do módulo do plano numa tabela fixa na própria função (`logistica` → "Estoque & Armazéns", `compras` → "Compras & Cotação"; conferir os nomes reais na tabela de planos antes de escrever).
  2. Se a tabela de planos tiver limites numéricos, impor por gatilho BEFORE INSERT em `depositos` e `produtos`, com mensagem "Seu plano permite até N …".
- **Critério de aceite:** tenant em plano sem Compras recebe "módulo não contratado" ao inserir um pedido pela API.
- **Esforço:** M — **Confiança:** confirmada no código para a função; a estrutura da tabela de planos não foi lida (suspeita quanto ao desenho da correção).

### EST-27 — Rascunho na nuvem: chave única global entre todos os usuários da plataforma

- **Severidade:** P2
- **Tipo:** SaaS
- **Onde:** `src/hooks/usePersistentState.ts:104-112` (`upsert(..., { onConflict: 'draft_key' })`); restrição viva `user_drafts_draft_key_key UNIQUE (draft_key)`; políticas `user_drafts_*_own` (`auth.uid() = user_id`).
- **Hoje:** a chave do rascunho é fixa por tela (ex.: `InventoryManagement_selectedProduct`) e única na tabela inteira. O primeiro usuário da plataforma que gravar uma chave passa a ser o dono; o `upsert` de qualquer outro usuário bate na linha alheia, é recusado pelo RLS e o erro é engolido. No banco há 41 rascunhos de 1 único usuário. As chaves também não levam o tenant: quem alterna entre empresas reabre o produto selecionado na outra.
- **Na fazenda:** não vaza dado (o RLS impede a leitura), mas a função "retomar de onde parei" só funciona para uma pessoa em todo o SaaS.
- **Correção:**
  1. Migration: trocar a restrição por `UNIQUE (user_id, draft_key)`.
  2. Hook: `onConflict: 'user_id,draft_key'`; compor a chave com o tenant ativo (`${tenantId}:${key}`); registrar o erro com `console.warn`.
  3. Não persistir na nuvem estados de seleção (`*_selectedProduct`, `*_requestedProducts`).
- **Critério de aceite:** dois usuários de empresas diferentes abrem a mesma tela e cada um tem seu rascunho salvo e restaurado.
- **Esforço:** P — **Confiança:** confirmada no código.

### EST-28 — Acabamento do Estoque

- **Severidade:** P3
- **Tipo:** defeito
- **Onde / Hoje / Correção (itens independentes):**
  1. `InventoryManagement.tsx:1052-1055` e `:1722`: a barra de nível usa `estoque_maximo`, que não existe, e cai em "saldo × 2" (sempre 50%). Usar o máximo real depois de EST-11, ou remover a barra.
  2. `InventoryManagement.tsx:898-946`: os minigráficos dos indicadores pedem `created_at`, que a consulta não traz. Remover.
  3. `InventoryManagement.tsx:1054` × `:1406` e `:1559`: "crítico" é `<` numa coluna e `<=` nos botões; com mínimo 0 e saldo 0 o item vira "Reposição" nos cards. Padronizar: crítico = mínimo maior que zero e saldo menor que o mínimo (igual ao indicador do servidor).
  4. `src/lib/movimentacaoEstoque.ts:70-81`: uma movimentação com vários itens faz um RPC por item; se o terceiro falha, os dois primeiros ficam gravados e a tela mostra erro. Criar `registrar_movimentacoes_estoque(payloads jsonb)` que roda tudo numa transação.
  5. `ConsumptionCart.tsx:271-281`: o carrinho de movimentação lista serviços e itens não estocáveis. Filtrar `is_storable = true` e `tipo = 'produto'` no modo movimentação.
  6. Sem trava de duplicidade de produto: dois itens com o mesmo nome ou o mesmo EAN são aceitos. Índice único parcial `(tenant_id, lower(btrim(nome))) WHERE deleted_at IS NULL` e `(tenant_id, ean) WHERE ean IS NOT NULL AND deleted_at IS NULL`, depois de conferir duplicados existentes.
  7. `MovementManagement.tsx:746`: `change={stat.change || '+4.2%'}` — valor fictício de reserva. Remover.
  8. `WarehouseDetails.tsx:54-58`: busca o depósito só por id e abre depósito excluído. Filtrar `tenant_id` e `deleted_at IS NULL`.
  9. `InventoryManagement.tsx:735-740`: inativar produto com histórico grava `is_active = false`, mas a lista não filtra nem sinaliza inativos. Mostrar etiqueta "Inativo" e filtro.
- **Critério de aceite:** cada item acima verificável na tela correspondente; para o item 4, forçar erro no segundo de três itens e conferir que nenhum foi gravado.
- **Esforço:** M (soma) — **Confiança:** confirmada no código.

### EST-29 — Lacunas do Estoque diante de um ERP agro de mercado

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** ausências conferidas por busca no código e nas colunas vivas.
- **Hoje / Na fazenda:**
  1. **Reserva de estoque**: não há quantidade reservada para protocolo sanitário agendado, dieta programada ou ordem de serviço aberta; o disponível é sempre o saldo físico.
  2. **Receituário**: o agronômico é texto concatenado na origem da saída (`MovementForm.tsx:333-341`); não há número, profissional, CREA, cultura, alvo, nem arquivo. Para medicamento de uso controlado (antimicrobianos, hormônios) não há receita veterinária.
  3. **Embalagens vazias de defensivo**: o formulário do produto avisa sobre logística reversa (`ProductForm.tsx:1069-1081`) e não há controle de devolução.
  4. **Estoque de terceiros e em terceiros**: insumo comprado e deixado no fornecedor para retirada parcelada (ver COM-22), produto em consignação, sêmen em botijão de central.
  5. **Sêmen e nitrogênio**: sem controle por touro, partida, botijão, caneca e nível de nitrogênio.
  6. **Curva ABC completa e classificação por giro** (EST-20) e **contagem cíclica** programada pela classe.
  7. **Etiqueta** de localização e de lote com código de barras.
  8. **Alertas**: nenhum aviso ativo (e-mail, push, painel inicial) de ruptura, vencimento ou inventário atrasado.
  9. **Rastreabilidade lote do produto → animais tratados**: existe coluna de lote e validade do frasco na sanidade (`20261213400000_sanidade_lote_e_validade_do_frasco.sql`); falta o relatório inverso "em que animais foi usado o lote X" para recolhimento.
- **Correção:** tratar como itens de roteiro, nesta ordem de valor para pecuária de corte: 8 (alertas), 9 (relatório de rastreabilidade), 1 (reserva para protocolo e dieta), 2 (receita veterinária e agronômica com anexo), 5 (sêmen), 4, 6, 7, 3.
- **Critério de aceite:** a definir item a item quando entrarem no plano.
- **Esforço:** G — **Confiança:** confirmada no código (ausências).

---

## Achados — Compras

### COM-01 — Alçada do pedido de compra é contornável por quatro caminhos

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** `src/pages/Purchasing/PurchaseOrder.tsx:330-349` (edição de pedido liberado), `:363` (status preservado na edição), `:452-469` (envio à fila e liberação feitos pelo navegador); `src/hooks/useApprovalQueue.ts:80-82` (qualquer erro devolve "sem alçada"); políticas vivas `pedidos_compra_insert` / `pedidos_compra_update` (só `fn_pode_modulo('compras_pedidos', 'write')`; não há gatilho de status em `pedidos_compra`); função viva `rpc_registrar_nota_entrada` (origem `supabase/migrations/20261214200000_nota_entrada_titulos_com_privilegio_elevado.sql`; nota sem `pedido_id` não passa por alçada); função viva `fn_aprovacao_atualiza_pedido`; política viva `approval_queue_update` (exige `admin_config write`); `src/pages/Admin/ApprovalCenter.tsx:288-315`.
- **Hoje:** a decisão "precisa de aprovação?" é tomada no navegador.
  1. **Edição:** pedido `ordered` (liberado) abre para edição e grava itens, fornecedor e valor novos mantendo `ordered`. Pedido `pending_approval` editado deixa na fila o `amount` antigo: o aprovador aprova um valor que não é o do pedido.
  2. **Falha silenciosa:** erro ao ler `approval_rules` ou ao inserir em `approval_queue` faz `submitForApproval` devolver `false`, e a tela libera o pedido (`status = 'ordered'`).
  3. **API:** quem tem `compras_pedidos write` grava `status = 'ordered'` direto, no INSERT ou no UPDATE. Nada no servidor impede.
  4. **Nota avulsa:** `rpc_registrar_nota_entrada` aceita nota sem pedido, de qualquer valor, com estoque e títulos. É a compra direta sem alçada. As 14 notas do banco hoje são todas sem pedido.
  Além disso: para aprovar um pedido na Central é preciso `admin_config write` (não `compras approve`), e o mesmo usuário aprova todas as etapas de uma regra com várias etapas (o gatilho `fn_aprovacao_sem_autoaprovacao` só barra o solicitante). Não há nenhuma linha em `approval_rules` em nenhum cliente.
- **Na fazenda:** alçada é o controle do dono sobre gerente e comprador ("acima de R$ 20 mil passa por mim"). Se basta editar o pedido depois de liberado, ou lançar a nota sem pedido, a alçada não protege nada; é o caminho clássico de superfaturamento e de fornecedor "da casa".
- **Correção:**
  1. Migration nova: função `fn_pedido_alcada_exigida(p_tenant uuid, p_valor numeric) RETURNS int` (STABLE, SECURITY DEFINER) que devolve o maior `stages` entre as regras ativas de `approval_rules` com `module = 'Pedidos de Compra'`, `min_amount <= p_valor` e (`max_amount IS NULL OR max_amount >= p_valor`); 0 quando nenhuma se aplica.
  2. Gatilho `trg_pedido_compra_alcada` BEFORE INSERT OR UPDATE em `pedidos_compra`, função `fn_pedido_compra_alcada()` (SECURITY DEFINER). Variável `v_interno := COALESCE(current_setting('tauze.pedido_status_interno', true), '') = '1'`.
     - (a) INSERT: `NEW.status := CASE WHEN fn_pedido_alcada_exigida(NEW.tenant_id, NEW.valor_total) > 0 THEN 'pending_approval' ELSE 'ordered' END` (ignora o que veio do cliente).
     - (b) UPDATE com `OLD.status IN ('partial', 'received', 'cancelled')` e mudança em `itens`, `valor_total`, `fornecedor_id`, `frete_valor` ou `desconto`: `RAISE EXCEPTION 'PEDIDO_TRAVADO: pedido recebido ou cancelado não pode ser alterado.'`.
     - (c) UPDATE com `OLD.status = 'ordered'` e mudança em `valor_total`, `fornecedor_id` ou `itens`: se a alçada para o novo valor for maior que zero, `NEW.status := 'pending_approval'`.
     - (d) Mudança de `status` feita fora de (a) e (c) e sem `v_interno`: aceitar só `ordered → cancelled` e `pending_approval → cancelled`; qualquer outra (inclusive `→ ordered`) `RAISE 'ALCADA: a situação do pedido é definida pela Central de Aprovações e pelas notas.'`.
     - Em `fn_aprovacao_atualiza_pedido` e em `fn_pedido_recalcula_status`, chamar `PERFORM set_config('tauze.pedido_status_interno', '1', true);` antes dos UPDATE.
  3. Gatilho AFTER INSERT OR UPDATE em `pedidos_compra`, função `fn_pedido_compra_enfileira()` (SECURITY DEFINER): quando `NEW.status = 'pending_approval'`, se não houver item `pending` em `approval_queue` com `reference_table = 'pedidos_compra'` e `reference_id = NEW.id::text`, inserir um (tenant, `farm_id = NEW.fazenda_id`, `type = 'Pedidos de Compra'`, `amount = NEW.valor_total`, `requester = lower(auth.jwt() ->> 'email')`, `description = 'Pedido ' || NEW.numero_pedido`, `total_stages` = alçada, `current_stage = 1`, `status = 'pending'`); se houver, atualizar `amount` e voltar `current_stage` para 1.
  4. `PurchaseOrder.tsx`: remover a chamada a `submitForApproval` e o UPDATE para `ordered` (linhas 452-469); depois do insert, ler o `status` devolvido por `.select().single()` para escolher o toast ("criada e enviada para aprovação" × "criada"). Na edição, não enviar `status` no payload.
  5. Compra sem pedido: parâmetro `tenants.settings.compras_nota_sem_pedido_ate` (R$; padrão nulo = sem limite, para não quebrar clientes atuais). Em `rpc_registrar_nota_entrada`, se `v_pedido IS NULL`, o parâmetro estiver definido e `v_total` for maior, exigir `fn_pode_modulo('compras', 'approve')`; sem ela, `RAISE 'NOTA_SEM_PEDIDO: notas acima de R$ % precisam de pedido aprovado.'`. Expor o parâmetro na aba de parâmetros de Compras (mesmo padrão de EST-19).
  6. Etapas (alinhar com o bloco de Administração): gravar em `approval_queue` quem aprovou cada etapa (coluna `aprovacoes jsonb`, acrescentando `{etapa, user_id, em}`) e, em `fn_aprovacao_sem_autoaprovacao`, recusar avanço de etapa por quem já aprovou uma etapa anterior do mesmo item. Permitir aprovar itens de `type = 'Pedidos de Compra'` com `compras approve` (hoje só `admin_config write`).
- **Critério de aceite:** com a regra "Pedidos de Compra ≥ R$ 10.000, 1 etapa": (a) pedido de R$ 15.000 nasce `pending_approval` e aparece na fila, mesmo se o navegador mandar `status = 'ordered'`; (b) `update pedidos_compra set status = 'ordered'` pela API é recusado; (c) pedido liberado de R$ 8.000 editado para R$ 12.000 volta a `pending_approval` e a fila mostra R$ 12.000; (d) com `compras_nota_sem_pedido_ate = 5000`, nota avulsa de R$ 6.000 é recusada para o operador e aceita para quem tem `approve`; (e) aprovar na Central continua liberando o pedido; (f) a nota contra o pedido continua mudando o status para `partial`/`received`.
- **Esforço:** M — **Confiança:** confirmada no código (tela, políticas e gatilhos vivos; contagem de `approval_rules` e de notas sem pedido no banco).

### COM-02 — A triagem da solicitação é pulada ao abrir uma cotação

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** `src/components/Forms/QuotationForm.tsx:117-123` (o seletor lista solicitações `pending` e `approved`); `src/pages/Purchasing/QuotationMap.tsx:319-325` (depois de gravar o mapa, muda a solicitação de `pending` para `approved`); função viva `fn_solicitacao_compra_exige_approve` (origem `supabase/migrations/20261214230000_compras_approve_imposto_no_servidor.sql`), que libera `approved` sem `approve` quando já existe `mapas_cotacao` com aquele `solicitacao_id`.
- **Hoje:** o comprador com `compras_pedidos write` e sem `approve` escolhe uma solicitação ainda em triagem, grava a cotação, e a tela passa a solicitação para `approved` ("Em Cotação"). O gatilho aceita porque o mapa já existe. `decidido_por` e `decidido_em` ficam vazios, e a recusa deixa de ser possível (o botão só aparece em `pending`). Pela API basta inserir um mapa com `solicitacao_id` e fazer o UPDATE.
- **Na fazenda:** a triagem existe para o gerente dizer "isso não se compra agora" (orçamento estourado, estoque sobrando em outro retiro). Se o comprador cota e aprova sozinho, a etapa é decorativa.
- **Correção:**
  1. `QuotationForm.tsx:121`: `.eq('status', 'approved')` no lugar de `.in('status', ['pending', 'approved'])`. Rótulo do seletor: "Preencher a partir de uma solicitação aprovada".
  2. `QuotationMap.tsx:319-325`: remover o UPDATE da solicitação.
  3. Migration: recriar `fn_solicitacao_compra_exige_approve` sem o bloco `if new.status = 'approved' and tg_op = 'UPDATE' and exists (select 1 from mapas_cotacao ...)`. Na mesma função, quando o status mudar para `approved` ou `rejected`, sobrescrever `NEW.decidido_por := auth.uid(); NEW.decidido_em := now();` (ignorar o que vier do cliente).
  4. Novo gatilho BEFORE INSERT OR UPDATE OF solicitacao_id em `mapas_cotacao`, função `fn_mapa_exige_solicitacao_aprovada()`: se `NEW.solicitacao_id` não for nulo e a solicitação não estiver `approved`, `RAISE 'SOLICITACAO_NAO_APROVADA: a solicitação precisa ser aprovada na triagem antes da cotação.'`.
- **Critério de aceite:** operador sem `approve` não vê solicitação pendente no seletor e recebe erro ao inserir pela API um mapa ligado a solicitação pendente; depois de o aprovador aprovar, a solicitação aparece no seletor e a cotação grava; `decidido_por` é sempre o usuário que aprovou.
- **Esforço:** P — **Confiança:** confirmada no código.

### COM-03 — Solicitação com vários itens vira cotação de um item só

- **Severidade:** P1
- **Tipo:** lacuna funcional
- **Onde:** `src/components/Forms/QuotationForm.tsx:312-326` (comentário "Traz o primeiro item da solicitação": usa `sol.itens[0]`); colunas vivas de `mapas_cotacao` (um `produto_id`, uma `quantidade`); `src/components/Forms/PurchaseOrderForm.tsx:118-171` (pedido a partir de um mapa = um item).
- **Hoje:** a solicitação grava `itens` (lista), mas a cotação aproveita só o primeiro item. Os demais saem do fluxo: não há cotação nem pedido para eles, e a solicitação já aparece "Em Cotação". O pedido gerado de uma cotação tem sempre um único item.
- **Na fazenda:** a requisição do retiro é uma lista ("sal mineral, vermífugo, arame, grampo, óleo 15W40"). O comprador cota a lista com 3 revendas e compra de 1 ou 2. Um item por mapa e por pedido multiplica o trabalho e faz item da lista ser esquecido.
- **Correção** (mantendo `mapas_cotacao` com um produto por linha, que é o que as telas já comparam):
  1. Migration: `mapas_cotacao` ganha `grupo_id uuid` (mapas criados juntos a partir da mesma solicitação) e `solicitacao_item_idx integer` (posição do item em `solicitacoes_compra.itens`); índice `(tenant_id, grupo_id)`.
  2. `QuotationForm`: ao escolher uma solicitação, listar todos os itens com caixa de seleção (marcados por padrão). Propostas em matriz fornecedor × item: preço por item; frete, prazo, condição e validade por fornecedor. Ao salvar, `QuotationMap` insere um mapa por item com o mesmo `grupo_id`, `solicitacao_id` e `solicitacao_item_idx`; o frete do fornecedor vai inteiro no mapa do primeiro item do grupo e zero nos demais.
  3. Lista de cotações: uma linha por `grupo_id` ("N itens"); a matriz mostra o custo total por fornecedor no grupo e permite contratar por item (vencedores diferentes) ou "contratar o grupo inteiro com o fornecedor X".
  4. `PurchaseOrderForm`: o seletor de cotações lista grupos; ao escolher, traz todos os itens do grupo cujo vencedor é o fornecedor escolhido. Com vencedores diferentes, botão "Gerar pedidos do grupo" cria um pedido por fornecedor (cada um passa pela alçada de COM-01).
  5. Solicitação: novo status `ordered` ("Atendida") quando todos os itens têm pedido (gatilho AFTER INSERT em `pedidos_compra` com `solicitacao_id`); no dossiê, itens sem cotação aparecem como "não cotado".
- **Critério de aceite:** solicitação com 3 itens → uma cotação com 3 fornecedores gera 3 mapas num grupo; contratar A para 2 itens e B para 1 → "Gerar pedidos do grupo" cria 2 pedidos (A com 2 itens, B com 1) e a solicitação fica "Atendida".
- **Esforço:** G — **Confiança:** confirmada no código.

### COM-04 — Solicitação editável e excluível depois de aprovada; solicitante é texto livre

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** `src/pages/Purchasing/PurchaseRequest.tsx:278-285` (edição sem olhar o status), `:299-300` (status mantido; `solicitante` digitado), `:392-408` (exclusão sem olhar o status), `:1010-1027` (Editar e Excluir em todas as abas); `src/components/Forms/PurchaseRequestForm.tsx:52, 120, 216`; FK viva `mapas_cotacao_solicitacao_id_fkey ... ON DELETE SET NULL` (o mesmo em `pedidos_compra`).
- **Hoje:** depois de aprovada (e até com cotação e pedido), a solicitação continua editável (itens, quantidades, valor mudam sem nova triagem) e excluível; a exclusão deixa cotação e pedido sem origem. "Solicitante" é um nome digitado: qualquer um escreve qualquer nome, e quem aprova pode aprovar a solicitação que ele mesmo criou.
- **Na fazenda:** saber quem pediu (e cobrar o uso depois) é o valor da requisição. Aprovar uma lista e ver depois outra lista no lugar é falha de controle.
- **Correção:**
  1. Migration: `solicitacoes_compra` ganha `criado_por uuid DEFAULT auth.uid()` (linhas antigas ficam nulas).
  2. Gatilho BEFORE UPDATE `fn_solicitacao_travada()`: se `OLD.status <> 'pending'` e mudar `itens`, `valor_estimado`, `titulo`, `data_limite` ou `departamento`, `RAISE 'SOLICITACAO_TRAVADA: solicitação já decidida não pode ser alterada. Recuse-a e abra outra.'`. Gatilho BEFORE DELETE: recusar se `OLD.status <> 'pending'` ou se existir `mapas_cotacao` ou `pedidos_compra` com aquele `solicitacao_id`.
  3. Em `fn_solicitacao_compra_exige_approve` (recriada em COM-02): recusar `approved`/`rejected` quando `auth.uid() = OLD.criado_por` e o tenant tiver mais de um usuário em `profiles` (mesmo critério de `fn_aprovacao_sem_autoaprovacao`).
  4. Tela: Editar e Excluir só para `pending`. O campo "Solicitante" nasce com o nome do usuário logado e passa a se chamar "Para quem (usuário final)"; o dossiê mostra também quem registrou (`criado_por`).
- **Critério de aceite:** solicitação aprovada não abre para edição nem é excluída (tela e API); quem criou não aprova a própria; o dossiê mostra quem registrou.
- **Esforço:** P — **Confiança:** confirmada no código.

### COM-05 — O recebimento não confere a nota contra o pedido

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** função viva `rpc_registrar_nota_entrada` (com `pedido_id`, confere só status `ordered`/`partial` e fornecedor); função viva `fn_pedido_recalcula_status` (origem `supabase/migrations/20261212120000_compras_recebimento_parcial_em_unidade_base.sql`: soma quantidade; produto fora do pedido é ignorado e excesso vira `received`); `src/components/Forms/EntryInvoiceForm.tsx:543-611` (itens do pedido viram itens da nota, todos editáveis); `src/pages/Purchasing/EntryInvoice.tsx:502-508` (aviso de total só depois de gravar).
- **Hoje:** com o pedido vinculado, a nota aceita preço unitário diferente do pedido, quantidade acima do que falta receber, produto que não estava no pedido e frete diferente do combinado. O pedido fica `received` quando a soma passa do pedido. Não há tolerância, registro de divergência nem bloqueio. O único aviso compara o total da nota com a soma dos itens, e aparece depois de gravado.
- **Na fazenda:** a conferência é na balança e na portaria: "pedimos 30 t de milho a R$ 62/sc, chegaram 31,5 t a R$ 65". Sem o confronto nota × pedido, o preço negociado na cotação não vale nada e a diferença vira custo do lote.
- **Correção:**
  1. Migration: parâmetros em `tenants.settings`: `compras_tolerancia_qtd_pct` (padrão 5) e `compras_tolerancia_preco_pct` (padrão 0). `notas_entrada` ganha `divergencias jsonb` e `divergencia_aceita_por uuid`.
  2. Nova função `fn_conferir_nota_pedido(p_tenant uuid, p_pedido uuid, p_itens jsonb, p_frete numeric, p_ignorar_nota uuid DEFAULT NULL) RETURNS jsonb` (lista de divergências). Para cada item da nota, achar em `pedidos_compra.itens` o item do mesmo `produto_id` e comparar em unidade-base: preço base da nota = `preco_unitario / embalagem_fator`; do pedido = `preco_unitario / coalesce(embalagem_fator, 1)`; quantidade = recebida em notas anteriores do pedido (mesma soma de `fn_pedido_recalcula_status`) + desta nota, contra a pedida. Tipos: `PRODUTO_FORA_DO_PEDIDO`; `QTD_ACIMA` (acima de pedido × (1 + tolerância/100)); `PRECO_ACIMA` (acima de pedido × (1 + tolerância/100)); `FRETE_ACIMA` (frete da nota > `frete_valor` do pedido + 0,01). Cada elemento: `{tipo, produto, pedido, nota}`.
  3. Em `rpc_registrar_nota_entrada`, quando `v_pedido` não for nulo: chamar a função; se a lista não estiver vazia, aceitar só com `p_nota->>'aceitar_divergencias' = 'true'` e `fn_pode_modulo('compras', 'approve')`, gravando `divergencias` e `divergencia_aceita_por = auth.uid()`; caso contrário `RAISE 'DIVERGENCIA_PEDIDO: ' || <lista legível>` (ex.: "Milho: preço R$ 65,00 > pedido R$ 62,00; quantidade 31.500 kg > 30.000 kg").
  4. RPC de leitura `rpc_conferir_nota_pedido(p_tenant_id, p_pedido_id, p_itens, p_frete)` (exige `compras read`) que só devolve o resultado da função, para o formulário chamar ao vincular o pedido e a cada mudança de item (debounce 500 ms).
  5. `InsumoEntryTable` / `EntryInvoiceForm`: com pedido vinculado, mostrar por linha "Pedido: qtd / preço" e pintar a divergência; botão "Lançar com divergência" só para quem tem `approve` (envia `aceitar_divergencias: true`).
  6. `EntryInvoice.tsx:510-521`: traduzir `DIVERGENCIA_PEDIDO` (remover o prefixo, manter a lista).
  7. Dossiê do pedido e da nota: listar as divergências aceitas e quem aceitou.
- **Critério de aceite:** pedido de 30.000 kg a R$ 1,00/kg: nota de 31.000 kg a R$ 1,00 passa; nota de 32.000 kg é recusada para o operador; nota a R$ 1,05 é recusada; o aprovador lança com divergência e ela aparece no dossiê; produto fora do pedido é recusado.
- **Esforço:** M — **Confiança:** confirmada no código.

### COM-06 — IPI, ICMS-ST e seguro da nota ficam fora do custo do estoque

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** `src/utils/parseNFeXML.ts:357-377` (no total, `vIPI` e `vST` só vão para `impostos`; `vSeg` não é lido), `:412-462` (impostos do item só informativos); `src/components/Forms/EntryInvoiceForm.tsx:653-684` (frete = `vFrete`, outras = `vOutro`, desconto = `vDesc`; itens com `despesa_adicional: 0`); função viva `rpc_registrar_nota_entrada` (base do custo = itens + frete + outras − desconto; devolve `divergencia`); `src/pages/Purchasing/EntryInvoice.tsx:502-508`.
- **Hoje:** `vNF` = produtos + IPI + ST + frete + seguro + outras − desconto. O total da nota e os títulos usam `vNF`, mas o custo que entra no estoque não inclui IPI, ICMS-ST nem seguro. A diferença vira um toast "Confira se há impostos (IPI, ST) fora dos itens", e a nota já foi gravada.
- **Na fazenda:** produtor pessoa física e a maioria das empresas agro não aproveitam crédito de IPI nem de ST: esses valores são custo. Defensivo, peça e lubrificante com ST entram no estoque subavaliados, e o custo de cada aplicação e de cada hora-máquina sai errado.
- **Correção:**
  1. `parseNFeXML.ts`: no total, ler `vSeg`. No item, expor em `NFeItem` os campos `vIPI`, `vST` (já lidos em `impostosItem`), `vSegItem`, `vFreteItem`, `vOutroItem`, `vDescItem` (de `<prod>`).
  2. `EntryInvoiceForm.tsx` (importação): `other_expenses = vOutro + vSeg`; em cada item, `despesa_adicional = round(vIPI + vST, 2)` do item. Frete e desconto continuam no nível da nota (o servidor já rateia).
  3. Migration: `tenant_config_fiscal` ganha `credita_ipi_st_compras boolean default false`. Quando verdadeiro, o formulário não soma IPI e ST na `despesa_adicional` (empresa que credita).
  4. Nota digitada: na seção de totais, campos "IPI" e "ICMS-ST" que, no envio, somam a `outras_despesas` (com legenda "entram no custo dos itens").
  5. No `handleSubmit` do formulário, antes de enviar: se `|total − (Σ itens + despesas + frete + outras − desconto)| > 0,05`, abrir confirmação "O total da nota (R$ X) não fecha com os itens (R$ Y). Lançar assim mesmo?", no lugar do toast pós-gravação.
- **Critério de aceite:** XML com produtos R$ 1.000, IPI R$ 50, ST R$ 120, seguro R$ 10 e frete R$ 20 → custo total no estoque R$ 1.200 e nenhuma divergência; com `credita_ipi_st_compras` ligado → R$ 1.030.
- **Esforço:** M — **Confiança:** confirmada no código.

### COM-07 — Títulos da nota nascem sem categoria, documento e data de emissão

- **Severidade:** P1
- **Tipo:** integração
- **Onde:** função viva `fn_nota_entrada_gerar_titulo` (origem `supabase/migrations/20261214200000_nota_entrada_titulos_com_privilegio_elevado.sql`: grava tenant, fazenda, fornecedor, descrição, valor, vencimento, status, método, `nota_entrada_id`, centro de custo e tipo de retenção); colunas vivas de `contas_pagar` (`categoria_id`, `documento`, `data_emissao`, `grupo_parcelas`, `parcela_num`, `parcela_total` existem e ficam nulas); função viva `financeiro_livro_caixa` (natureza LCDPR = `categorias_sistema.natureza_lcdpr` da categoria do título; documento = `contas_pagar.documento`); `src/pages/Admin/CategoryManagement.tsx:35-612` (campo `categoria_financeira_id` da categoria de produto).
- **Hoje:** no banco, o único título com `nota_entrada_id` está sem categoria, sem documento e sem data de emissão (confere com o teste ao vivo de 08/12). No livro caixa / LCDPR esses pagamentos saem sem natureza e sem número do documento; nos relatórios por categoria, caem em "sem categoria". Nenhuma das 816 categorias de produto tem `categoria_financeira_id` preenchida, então hoje nem dá para derivar a categoria do item.
- **Na fazenda:** o LCDPR pede, por lançamento, o documento e a natureza (custeio, investimento). Compra de insumo é a maior saída de caixa do produtor; sem natureza, o contador reclassifica tudo à mão no fim do ano.
- **Correção:**
  1. Migration: recriar `fn_nota_entrada_gerar_titulo` com os parâmetros adicionais `p_categoria_id uuid`, `p_documento text`, `p_data_emissao date`, `p_grupo uuid`, `p_parcela_num int`, `p_parcela_total int`, gravando nas colunas correspondentes. Manter a assinatura antiga como sobrecarga que chama a nova com nulos.
  2. Em `rpc_registrar_nota_entrada`: `v_documento := 'NF ' || v_numero || coalesce('-' || nullif(v_serie, ''), '')`; `v_grupo := gen_random_uuid()`; numerar as parcelas de `p_contas` pela ordem (`parcela_num`, `parcela_total`); `p_data_emissao = v_emissao`. Categoria dos títulos do fornecedor, nesta ordem: `nullif(p_nota->>'categoria_id', '')::uuid`; a `categoria_financeira_id` da categoria do produto do item de maior `valor_total`; `(tenants.settings->>'compras_categoria_padrao_id')::uuid`. Títulos de Funrural e de retenções (COM-17): `(tenants.settings->>'tributos_retidos_categoria_id')::uuid`.
  3. Se, depois disso, a categoria do título do fornecedor for nula e o cliente usar LCDPR (conferir a coluna que `src/pages/Admin/FiscalSettings.tsx` grava para isso), `RAISE 'CATEGORIA_OBRIGATORIA: escolha a categoria financeira da nota (usada no LCDPR).'`.
  4. `EntryInvoiceForm` (Passo 03): seletor "Categoria financeira" com as categorias de despesa (mesma consulta do formulário de Contas a Pagar), pré-selecionado pela regra do item 2; enviar `categoria_id` em `p_nota`.
  5. Configuração fiscal: os dois padrões (`compras_categoria_padrao_id`, `tributos_retidos_categoria_id`). Admin > Categorias: destacar "Categoria financeira" nas categorias de produto.
- **Critério de aceite:** nota de ração com 2 parcelas → 2 títulos com a categoria financeira escolhida, `documento = 'NF 123-1'`, `data_emissao` igual à da nota, `parcela_num` 1 e 2 de `parcela_total` 2; depois da baixa, a linha do livro caixa sai com natureza e documento.
- **Esforço:** M — **Confiança:** confirmada no código e no banco.

### COM-08 — Excluir a nota apaga título já compensado em parte por adiantamento

- **Severidade:** P1
- **Tipo:** integração
- **Onde:** função viva `rpc_excluir_nota_entrada` (recusa só título `PAGO`; depois `delete from contas_pagar where id = any(v_contas)`); função viva `compensar_adiantamento` (compensação parcial reduz `contas_pagar.valor_total`, mantém `PENDENTE` e grava `adiantamentos_compensacoes.titulo_id`); restrições vivas de `adiantamentos_compensacoes` (sem FK para o título).
- **Hoje:** adiantamento de R$ 5.000 ao fornecedor; R$ 2.000 compensados num título de R$ 3.800 da nota → o título fica PENDENTE com R$ 1.800. Excluir a nota apaga o título; a compensação de R$ 2.000 continua apontando para um título que não existe, e o adiantamento segue com R$ 2.000 "utilizados". O dinheiro some: não está no adiantamento nem em título.
- **Na fazenda:** adiantamento a revenda e a cerealista é rotina (pagamento antecipado para travar preço). Perder o rastro de parte dele é diferença de caixa que ninguém acha.
- **Correção:**
  1. Migration: em `rpc_excluir_nota_entrada`, logo depois de montar `v_contas`: `IF EXISTS (SELECT 1 FROM adiantamentos_compensacoes c WHERE c.tenant_id = p_tenant_id AND c.titulo_tipo = 'PAGAR' AND c.titulo_id = ANY(v_contas) AND NOT c.estornada) THEN RAISE EXCEPTION 'NOTA_COM_COMPENSACAO: há compensação de adiantamento nas parcelas desta nota. Estorne a compensação em Financeiro antes de excluir.'; END IF;`.
  2. Gatilho BEFORE DELETE em `contas_pagar`, função `fn_titulo_com_compensacao()`, com a mesma regra (mensagem `TITULO_COM_COMPENSACAO`), para nenhuma outra exclusão de título deixar compensação órfã. Fazer o mesmo em `contas_receber` com `titulo_tipo = 'RECEBER'`.
  3. Antes de aplicar, rodar `select count(*) from adiantamentos_compensacoes c where c.titulo_tipo = 'PAGAR' and not exists (select 1 from contas_pagar t where t.id = c.titulo_id)` e relatar ao dono se houver órfãs (corrigir dado é decisão dele).
  4. `EntryInvoice.tsx:543-547`: traduzir `NOTA_COM_COMPENSACAO`.
- **Critério de aceite:** compensar parcialmente um título da nota e tentar excluir a nota → recusado com a mensagem; estornar a compensação → a exclusão passa e o adiantamento volta ao saldo anterior.
- **Esforço:** P — **Confiança:** confirmada no código (funções vivas); o efeito ponta a ponta precisa de teste ao vivo.

### COM-09 — Não existe devolução de compra; o único "desfazer" é excluir a nota inteira

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** nenhuma tabela ou função de devolução de compra em `supabase/migrations` nem tela em `src/pages/Purchasing/`; função viva `rpc_excluir_nota_entrada` (exclusão física, sem motivo; recusada se o estoque já foi consumido, via `estornar_movimentacao`); `src/pages/Purchasing/EntryInvoice.tsx:559-575` (confirmação sem motivo).
- **Hoje:** mercadoria devolvida (vacina que chegou fora da temperatura, ração úmida, peça errada) só sai por saída manual a custo médio, e o título continua cheio; ou exclui-se a nota inteira, o que apaga o documento fiscal e é recusado se parte já foi usada. A exclusão não pede motivo e só fica no `tr_audit_elite`.
- **Na fazenda:** devolução parcial é comum; o fornecedor emite a nota de devolução (ou o produtor emite a NF de produtor) e abate do boleto. O estoque tem de sair pelo custo da entrada original e o título tem de cair.
- **Correção:**
  1. Migration: tabela `devolucoes_compra (id uuid pk, tenant_id, fazenda_id, nota_entrada_id uuid references notas_entrada, numero_nf_devolucao text, data date not null, motivo text not null, valor_total numeric not null, itens jsonb not null, criado_por uuid default auth.uid(), created_at timestamptz default now())`, com RLS igual à de `notas_entrada`. `itens`: `[{nota_item_id, produto_id, quantidade_base, custo_unitario, lote, deposito_id}]`.
  2. RPC `rpc_devolver_compra(p_tenant_id uuid, p_nota_id uuid, p_itens jsonb, p_motivo text, p_numero_nf text, p_data date)` (INVOKER, exige `compras write`, motivo com 10 caracteres ou mais): por item, quantidade ≤ `notas_entrada_itens.quantidade_estoque` − já devolvida; insere SAIDA em `movimentacoes_estoque` no depósito e lote do item, com `custo_unitario = notas_entrada_itens.custo_unitario_estoque`, `origem_destino = 'Devolução NF ' || numero || ' #' || left(nota_id::text, 8)` e `observacao = 'devolucao_compra:' || <id da devolução>`. Valor = Σ quantidade × custo. Abater o valor dos títulos `PENDENTE` da nota, do último vencimento para o primeiro (UPDATE de `valor_total`; título que zera vira `CANCELADO`). Se sobrar valor (títulos já pagos), registrar crédito com o fornecedor como adiantamento `FORNECEDOR` pela função de adiantamento existente.
  3. `fn_pedido_recalcula_status`: descontar as quantidades de `devolucoes_compra` das notas do pedido (o pedido volta a `partial` se a devolução abrir saldo).
  4. Tela: ação "Devolver" na lista de notas; modal com os itens da nota (quantidade a devolver por item), motivo e número da NF de devolução; dossiê da nota lista as devoluções. Excluir nota passa a pedir motivo (10 caracteres ou mais), gravado numa tabela `notas_entrada_excluidas (id, tenant_id, nota_id, numero_nota, fornecedor_id, valor_total, motivo, excluido_por, excluido_em)` preenchida por `rpc_excluir_nota_entrada` (novo parâmetro `p_motivo`), e é recusada para nota com devolução.
- **Critério de aceite:** nota de 100 frascos; devolver 10 com motivo → o estoque cai 10 ao custo de entrada, o título cai no mesmo valor e a nota mostra a devolução; devolver mais que o saldo é recusado.
- **Esforço:** G — **Confiança:** confirmada no código (ausência).

### COM-10 — "Análise de preço" sem rota e com colunas inexistentes; o sistema não tem histórico de preço

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/pages/Purchasing/PriceAnalysis.tsx:79-109` (consulta `movimentacoes_estoque` com `produtos(nome, categoria, unidade_medida)` e lê `mov.valor_unitario`), `:132-135` ("Saving" = média − mínimo); colunas vivas: `produtos.categoria` e `movimentacoes_estoque.valor_unitario` não existem (são `categoria_id` e `custo_unitario`); `src/routes/ComprasRoutes.tsx` (sem rota); nenhum import do componente em `src/`.
- **Hoje:** a tela é inacessível e, se fosse acessada, a consulta falharia (embed com coluna inexistente) e os preços seriam `NaN`. Mesmo corrigida, leria entradas do razão (estorno, transferência e inventário incluídos) em vez de notas. Não há em lugar nenhum "último preço pago" por produto e fornecedor.
- **Na fazenda:** preço de insumo é sazonal (sal e milho na seca, fertilizante antes do plantio). O comprador precisa ver "paguei R$ 3,10/kg em maio na revenda A" antes de fechar a cotação.
- **Correção:**
  1. Reescrever a consulta sobre `notas_entrada_itens` com `notas_entrada!inner(data_emissao, fornecedor_id, fazenda_id, parceiros(nome))` e `produtos(nome, unidade_medida, categoria_id)`, período (padrão 12 meses) e fazenda (`applyFarmFilter` na nota). Preço em unidade-base = `preco_unitario / embalagem_fator`; custo posto na fazenda = `custo_unitario_estoque`.
  2. Por produto: último preço (data e fornecedor), média ponderada pela quantidade, mínimo, máximo, variação do último contra a média, e o mesmo por fornecedor; gráfico de linha no tempo; exportação CSV/XLSX.
  3. Remover o "Saving" desta tela.
  4. Rota `/compras/precos` em `ComprasRoutes.tsx` (dentro do guarda `compras`) e item "Histórico de preços" no menu de Compras.
  5. `QuotationForm`: ao lado de cada proposta, "Último pago: R$ X (fornecedor, data)" e a variação percentual; `PurchaseOrderForm`: o mesmo por item.
- **Critério de aceite:** produto com 3 notas em 6 meses → a tela mostra último, média e máximo corretos em R$/kg; a cotação mostra o último preço pago.
- **Esforço:** M — **Confiança:** confirmada no código e nas colunas vivas.

### COM-11 — Compras: isolamento por fazenda e permissão de leitura só na tela

- **Severidade:** P1
- **Tipo:** SaaS
- **Onde:** políticas vivas `*_select` de `solicitacoes_compra`, `mapas_cotacao`, `pedidos_compra`, `notas_entrada`, `notas_entrada_itens`, `parceiros`, `approval_queue` e `contas_pagar` (todas `tenant_id = get_auth_tenant()`, sem módulo nem fazenda); função viva `rpc_registrar_nota_entrada` (usa o `fazenda_id` do payload; não confere a fazenda do depósito dos itens nem a do pedido); `src/routes/ComprasRoutes.tsx:80-87` (`/compras/nota` sem guarda de subpermissão, ao contrário das demais).
- **Hoje:** qualquer usuário autenticado da empresa lê pela API pedidos, preços pagos, notas e fornecedores com banco, agência, conta e PIX, mesmo sem `compras read`. Um usuário restrito à fazenda A lança nota com `fazenda_id` da B ou com itens indo para depósito da B; a nota pode ficar com fazenda diferente da do pedido e da dos depósitos.
- **Na fazenda:** dado bancário de fornecedor é o alvo da fraude de pagamento; preço pago é informação comercial. Grupo com várias fazendas espera que um gerente não opere a compra do outro.
- **Correção:**
  1. Usar `fn_pode_fazenda` (especificada em EST-12; se EST-12 ainda não foi aplicado, criá-la aqui com a mesma especificação).
  2. SELECT: `solicitacoes_compra`, `mapas_cotacao`, `pedidos_compra` → `tenant_id = get_auth_tenant() AND fn_pode_modulo('compras_pedidos', 'read') AND (fazenda_id IS NULL OR fn_pode_fazenda(fazenda_id))`; `notas_entrada` → `(fn_pode_modulo('compras', 'read') OR fn_pode_modulo('financeiro', 'read'))` + fazenda; `notas_entrada_itens` → `EXISTS` da nota visível; `parceiros` → `read` em qualquer um de `compras_fornecedores`, `comercial_clientes`, `financeiro`, `logistica`, `bovinocultura`.
  3. Dados bancários: mover `banco`, `agencia`, `conta`, `chave_pix` (e os campos novos de COM-13) para a tabela `parceiros_dados_bancarios (parceiro_id pk, tenant_id, ...)` com SELECT só para `financeiro read` ou `compras_fornecedores write`; ajustar `SupplierManagement.tsx` e `SupplierForm.tsx` para ler/gravar nela.
  4. `rpc_registrar_nota_entrada`: com pedido, `v_fazenda` = fazenda do pedido; exigir `fn_pode_fazenda(v_fazenda)`; para cada item estocável, exigir `depositos.fazenda_id = v_fazenda` (`RAISE 'DEPOSITO_OUTRA_FAZENDA: o depósito de "<produto>" é de outra fazenda.'`).
  5. Ensaiar com os três usuários do tenant QA de Compras (leitura, operador, aprovador) e com um usuário só de Financeiro antes de aplicar.
- **Critério de aceite:** usuário sem `compras read` recebe lista vazia em `pedidos_compra` pela API; usuário só da fazenda A não lança nota com depósito da B; o Financeiro continua vendo a nota de origem dos títulos; usuário de Compras sem Financeiro não lê a conta bancária do fornecedor.
- **Esforço:** G — **Confiança:** confirmada no código (políticas vivas). O efeito colateral em telas de outros módulos é suspeita e exige teste ao vivo.

### COM-12 — Painel de Compras: botões sem ação, "Saving" calculado errado e gráficos fabricados

- **Severidade:** P2
- **Tipo:** decorativo
- **Onde:** `src/pages/Purchasing/PurchasingDashboard.tsx:326-333` (IA COPILOT e NOVA REQUISIÇÃO sem `onClick`), `:428` (VER TODAS), `:533-537` (Relatório BI, Auditoria NF), `:151-161` (Saving), `:181-189` e `:203-208` (minigráficos = total × 0,45 … 1), `:214-223` ("Agilidade de Fluxo" e "Acuracidade Orç." sempre "---"), `:167-169` (`pendingValue` inclui cancelados).
- **Hoje:** "Saving Acumulado" soma, de cada mapa (aberto ou fechado), o maior menos o menor **preço unitário**, sem quantidade e sem frete: R$ 0,05/kg de diferença numa cotação de 30 t aparece como R$ 0,05. Os minigráficos desenham uma rampa inventada. O valor pendente conta pedidos cancelados (inclusive os 6 `canceled`, COM-15).
- **Correção:**
  1. NOVA REQUISIÇÃO → `navigate('/compras/solicitacao?novo=1')` e, em `PurchaseRequest.tsx`, abrir o formulário quando `novo=1`; VER TODAS → `/compras/solicitacao`; Auditoria NF → `/compras/nota`; remover IA COPILOT e Relatório BI.
  2. Saving: incluir `quantidade, status` em `quotationsQuery`; só mapas `closed`; por mapa, `resumirCotacao(q)` e economia = `maior.custoTotal − vencedor.custoTotal` (o custo total já tem quantidade e frete). Mostrar também o total contratado.
  3. Minigráficos: `buildSparkline` sobre dados reais (mapas fechados por `created_at`) ou remover.
  4. "Agilidade de Fluxo" = média de dias entre `solicitacoes_compra.created_at` e `pedidos_compra.created_at` dos pedidos com `solicitacao_id`; remover "Acuracidade Orç.".
  5. Valor pendente: só `pending_approval`, `ordered`, `partial`.
- **Critério de aceite:** mapa fechado de 30.000 kg com propostas R$ 1,00 e R$ 1,05 (frete zero) → Saving R$ 1.500; nenhum botão do painel fica sem ação.
- **Esforço:** P — **Confiança:** confirmada no código.

### COM-13 — Fornecedor: avaliação e mapa fictícios; cadastro sem trava de duplicidade nem controle de dados bancários

- **Severidade:** P2
- **Tipo:** decorativo
- **Onde:** `src/pages/Purchasing/SupplierManagement.tsx:271` (`rating = min(5, 3 + gasto / 100.000)`), `:317-338` ("Rating Médio Rede"), `:465-478` (duplicidade só pelo texto exato do documento), `:412-448` (dados bancários gravados sem trilha própria); `src/components/Modals/SupplierNetworkMapModal.tsx:40-57` (coordenada = capital do estado + deslocamento pelo hash do id; sem estado, ponto aleatório no Centro-Oeste); índices vivos de `parceiros` (nenhum único além da PK); função viva `rpc_registrar_nota_entrada` (não confere `parceiros.status`).
- **Hoje:** a "nota" do fornecedor sobe com o quanto se gastou com ele: 5 estrelas para quem mais vendeu, não para quem entregou melhor. O mapa põe pontos em lugares inventados. O mesmo CNPJ com e sem máscara passa como dois fornecedores (hoje o banco não tem duplicados). Conta e PIX trocam sem aviso a quem paga. Fornecedor bloqueado some dos seletores, mas a API aceita nota e pedido para ele.
- **Na fazenda:** avaliação de fornecedor (pontualidade, conformidade, preço) separa a revenda séria da que atrasa vacina na campanha. Troca de conta bancária é o golpe mais comum contra o contas a pagar.
- **Correção:**
  1. Avaliação real no lugar do rating: função `fn_avaliacao_fornecedor(p_tenant uuid, p_fornecedor uuid, p_meses int DEFAULT 12) RETURNS jsonb` com pontualidade = % de notas com pedido em que `notas_entrada.data_entrada <= pedidos_compra.previsao_entrega`; conformidade = % de notas sem `divergencias` (COM-05) e sem devolução (COM-09); quantidade de notas; valor comprado. Nota = 5 × (0,5 × pontualidade + 0,5 × conformidade), só com 3 notas ou mais (abaixo, "sem histórico"). Usar na lista, nos cards, no filtro e na exportação; renomear "Rating" para "Avaliação (12 meses)".
  2. Mapa: plotar só fornecedores com município conhecido, no centro do município (usar a fonte de municípios IBGE de `src/components/Forms/UI/CodMunIbgeField.tsx`, conferir se ela tem coordenadas; se não tiver, agregar por estado e escrever "posição aproximada por estado"). Remover o ponto aleatório.
  3. Migration: índice único parcial `(tenant_id, regexp_replace(cnpj_cpf, '\D', '', 'g')) WHERE cnpj_cpf IS NOT NULL AND btrim(cnpj_cpf) <> '' AND anonimizado_em IS NULL`. Na tela, comparar só os dígitos.
  4. Dados bancários (na tabela de COM-11, item 3): `titular_documento`, `tipo_conta` ('CORRENTE' | 'POUPANCA' | 'PAGAMENTO'), `alterado_em`, `alterado_por` (gatilho BEFORE UPDATE preenche quando banco/agência/conta/PIX mudam). Formulário: avisar quando `titular_documento` difere do documento do fornecedor. Contas a Pagar (alinhar com o bloco Financeiro): na baixa, alertar "dados bancários alterados há N dias" quando a alteração tiver menos de 30 dias.
  5. Servidor: em `rpc_registrar_nota_entrada` e no gatilho de pedido de COM-01, recusar fornecedor `BLOQUEADO` (`RAISE 'FORNECEDOR_BLOQUEADO: <nome> está bloqueado: <motivo_status>.'`).
  6. Produtor rural: campos opcionais `inscricao_produtor_rural`, `nirf`, `caf` ao lado do CAR.
- **Critério de aceite:** fornecedor com 4 notas, 3 no prazo e 3 sem divergência → avaliação 3,75; CNPJ repetido com máscara diferente é recusado; nota para fornecedor bloqueado é recusada pela API; trocar o PIX grava data e usuário e a baixa avisa.
- **Esforço:** M — **Confiança:** confirmada no código.

### COM-14 — Cotação: condição de pagamento e validade ignoradas; contratação sem justificativa nem registro

- **Severidade:** P2
- **Tipo:** regra de negócio
- **Onde:** `src/components/Forms/QuotationForm.tsx:50-55, 555-580` (captura `payment_terms` e `validity`); `src/pages/Purchasing/utils/cotacao.ts:62-81` (custo total = preço × quantidade + frete; condição e validade só copiadas), `:114-128` (`motivoNaoAprovar` não olha validade); `src/pages/Purchasing/components/QuotationMatrixModal.tsx:93-107` (não exibe condição nem validade); `src/pages/Purchasing/QuotationMap.tsx:403-478` (contrata sem justificativa); colunas vivas de `mapas_cotacao` (sem quem contratou, quando, justificativa); gatilho vivo `trg_mapa_cotacao_exige_approve` (só olha a mudança de status: mapa fechado continua alterável em `dados_fornecedores` pela API); `src/components/Forms/PurchaseOrderForm.tsx:133-171` (condição da proposta não vai para o pedido; preço e fornecedor editáveis).
- **Hoje:** "R$ 10.000 à vista" e "R$ 10.150 em 60 dias" são comparadas só pelo valor nominal; proposta vencida pode ser contratada; escolher a mais cara não pede motivo; não fica registrado quem contratou nem quando; depois de fechado, o preço do vencedor pode ser alterado pela API; o pedido gerado aceita preço e fornecedor diferentes do contratado.
- **Na fazenda:** prazo de pagamento vale dinheiro: com juro de 1% ao mês, 60 dias valem 2%. Insumo de safra é comprado "para a colheita". A auditoria pergunta "por que não o menor preço?".
- **Correção:**
  1. Padronizar o seletor de condição do `QuotationForm` com valores que tragam os dias: `{ value: 'a_vista', dias: [0] }`, `'28'`, `'30'`, `'30/60'`, `'30/60/90'`, `'safra'` (data única informada) — os mesmos de COM-19.
  2. `cotacao.ts`: `Proposta` ganha `prazoMedioPagamentoDias` (média dos dias da condição) e `custoPresente = custoTotal / (1 + taxa/100) ^ (prazoMedioPagamentoDias / 30)`, com `taxa` = `tenants.settings.compras_taxa_mensal_pct` (padrão 1). `menor` passa a ser o de menor `custoPresente`. A matriz e a lista mostram as duas colunas (custo total e custo a valor presente), a condição e a validade; proposta com `validity < hoje` aparece "vencida" e `motivoNaoAprovar` devolve "Proposta vencida em dd/mm.".
  3. Migration: `mapas_cotacao` ganha `contratado_por uuid`, `contratado_em timestamptz`, `justificativa text`. Em `fn_mapa_cotacao_exige_approve`: ao fechar, `NEW.contratado_por := auth.uid(); NEW.contratado_em := now();`; se `OLD.status = 'closed'` e mudar `dados_fornecedores`, `quantidade` ou `produto_id`, `RAISE 'MAPA_ENCERRADO: cotação contratada não pode ser alterada.'`.
  4. Contratar proposta que não é a de menor custo presente: o modal de confirmação pede justificativa (15 caracteres ou mais; atalhos "prazo de entrega", "qualidade / marca", "fornecedor homologado", "disponibilidade") e grava em `justificativa`.
  5. Pedido gerado da cotação: levar a condição da proposta para o pedido (campo de COM-15). Se o preço unitário ou o fornecedor forem alterados em relação ao vencedor, pedir confirmação e acrescentar em `observacoes` "Alterado em relação à cotação: preço de X para Y". No servidor (gatilho de COM-01), recusar `fornecedor_id` diferente do vencedor quando `cotacao_id` não for nulo.
- **Critério de aceite:** propostas A R$ 10.000 à vista e B R$ 10.150 em 60 dias, taxa 1% → B aparece como menor custo presente (≈ R$ 9.950); contratar A pede justificativa; proposta com validade de ontem não é contratável; `contratado_por` gravado; alterar mapa fechado pela API é recusado.
- **Esforço:** M — **Confiança:** confirmada no código.

### COM-15 — Pedido: condição, natureza e financeiro decorativos; sem cancelar, sem PDF; pedidos `canceled` invisíveis

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/components/Forms/PurchaseOrderForm.tsx:62-79` (natureza, condição, parcelas, conta, "Gerar Financeiro"), `:220-237` (na edição tudo volta para "à vista" e desmarcado), `:268-295` (parcelas contadas de hoje); `src/pages/Purchasing/PurchaseOrder.tsx:354-365` (payload grava só `forma_pagamento`), `:510-551` (DELETE físico; o bloqueio de pedido recebido é só na tela), `:553-569` (exporta só a página), `:90-91` e `:207` (abas por `cancelled`); banco: 6 linhas de `pedidos_compra` com `status = 'canceled'` (outra grafia) e nenhum CHECK de status; FK viva `notas_entrada_pedido_id_fkey ... ON DELETE SET NULL`; sem índice único de `numero_pedido`.
- **Hoje:** a tela simula parcelas, conta e "Gerar Financeiro", mas nada disso é gravado (o financeiro nasce na nota, por desenho). Ao editar, a condição volta a "à vista". Pedido não se cancela: exclui-se; pela API, pedido recebido pode ser excluído e as notas perdem o vínculo. Não há PDF do pedido para mandar ao fornecedor. Os 6 pedidos `canceled` não aparecem em nenhuma aba.
- **Na fazenda:** o pedido é o documento enviado à revenda: condição de pagamento, local de entrega e PDF. Cancelar com motivo é o normal; apagar some com a história.
- **Correção:**
  1. Migration: `pedidos_compra` ganha `condicao_pagamento text`, `parcelas_dias int[]`, `local_entrega text`, `centro_custo text`, `motivo_cancelamento text`, `cancelado_por uuid`, `cancelado_em timestamptz`. `UPDATE pedidos_compra SET status = 'cancelled' WHERE status = 'canceled';` e `ADD CONSTRAINT pedidos_compra_status_chk CHECK (status IN ('pending_approval', 'ordered', 'partial', 'received', 'cancelled'))`. Índice único `(tenant_id, numero_pedido)` (hoje sem duplicados).
  2. Gatilho BEFORE DELETE em `pedidos_compra`: recusar se existir nota com o `pedido_id` ou se o status não for `pending_approval`/`cancelled`.
  3. RPC `rpc_cancelar_pedido(p_tenant_id uuid, p_pedido_id uuid, p_motivo text)`: exige `compras_pedidos write` e motivo com 10 caracteres ou mais; `pending_approval`/`ordered` sem nota → `cancelled`; `partial` → `received` com `motivo_cancelamento = 'Saldo cancelado: ' || p_motivo`; grava quem e quando; cancela o item `pending` da `approval_queue` do pedido. Usar `set_config('tauze.pedido_status_interno', '1', true)` (COM-01).
  4. `PurchaseOrderForm`: remover "Natureza da Operação", "Conta" e "Gerar Financeiro"; manter a condição (seletor de COM-19) como previsão, com o texto "o contas a pagar nasce na nota", gravando `condicao_pagamento`/`parcelas_dias`; campos "Local de entrega" e "Centro de custo" (lista fechada da nota). Na edição, carregar o que foi gravado.
  5. `EntryInvoiceForm.vincularPedido`: pré-preencher condição e centro de custo a partir do pedido.
  6. Lista: ações "Cancelar" (com motivo) e "PDF". PDF com dados da empresa (`companies`), fornecedor, itens (com embalagem), frete, condição, local e previsão de entrega, número e data.
- **Critério de aceite:** pedido com condição "30/60" reabre com "30/60"; cancelar pede motivo e o pedido vai para o histórico como cancelado; excluir pedido recebido pela API é recusado; os 6 pedidos antigos aparecem no histórico; o PDF sai com os itens.
- **Esforço:** M — **Confiança:** confirmada no código e no banco.

### COM-16 — Importação do XML: unidade trocada sem conversão, lote e validade ignorados, nota de outro destinatário aceita

- **Severidade:** P1
- **Tipo:** defeito
- **Onde:** `src/components/Forms/InsumoEntryTable.tsx:198-208` e `:237-247` (o vínculo automático troca `unidade` pela do cadastro e mantém a quantidade do XML; não escolhe embalagem), `:183-212` (de-para só por código, sem unidade nem fator); `src/utils/parseNFeXML.ts:396-476` (não lê `<rastro>` nem `infAdProd`), `:322-355` (não lê `tpNF`, `finNFe`, `protNFe/cStat`), `:515-535` (`readAsText(file, 'UTF-8')`, apesar do comentário sobre WINDOWS-1252); `src/components/Forms/EntryInvoiceForm.tsx:691-705` (o destinatário só é usado para nota emitida pelo próprio comprador); função viva `rpc_registrar_nota_entrada` (duplicidade por fornecedor + número + série + modelo, não pela chave).
- **Hoje:**
  - XML com "40 SC" de sal mineral e produto cadastrado em kg: o item vira "40 kg"; o estoque recebe 40 kg em vez de 1.000 kg e o custo por kg fica 25 vezes maior. Nada avisa: a unidade do XML é sobrescrita e se perde.
  - Medicamento e vacina trazem lote e validade no grupo `<rastro>` da NF-e; o sistema não lê e obriga digitar (ou deixa sem, ver EST-06).
  - Nota destinada a outra empresa ou CPF é importada como do cliente; XML sem autorização (sem `protNFe`/`cStat 100`), nota de devolução (`finNFe = 4`) e complementar (`finNFe = 2`) entram como compra comum.
  - A mesma chave de acesso pode ser lançada duas vezes se o emitente for vinculado a cadastros diferentes; XML em Windows-1252 chega com acentuação corrompida.
- **Na fazenda:** sal, ração e adubo são vendidos em saco, tonelada ou big bag; vacina em frasco ou dose. Errar a conversão uma vez estraga o custo médio do produto dali em diante e o saldo do almoxarifado.
- **Correção:**
  1. `InsumoItem` ganha `xml_unidade` e `xml_quantidade` (preservar `uCom` e `qCom`). No vínculo (automático e manual), se `xml_unidade` normalizada (maiúsculas, sem ponto) for diferente da `unidade_medida` do produto: procurar em `produto_embalagens` uma embalagem cuja `descricao` normalizada seja igual a `xml_unidade` ou comece pelo nome equivalente (SC → "SACO", CX → "CAIXA", FR → "FRASCO", BD → "BALDE"); para TN/TON com base kg, fator 1000 (usar `src/utils/unidades.ts`). Achou: preencher `embalagem_id`, `embalagem_fator`, `embalagem_nome`. Não achou: `unidade_pendente: true`.
  2. Item com `unidade_pendente` mostra "XML em SC, cadastro em kg: escolha a embalagem ou informe quantos kg tem 1 SC" (campo numérico que, ao salvar a nota, cria a embalagem no produto). O `handleSubmit` recusa a nota enquanto houver item pendente.
  3. Migration: `produto_fornecedor_de_para` ganha `unidade_fornecedor text` e `embalagem_id uuid`; ao confirmar o vínculo, gravar; no próximo XML do mesmo fornecedor e código, aplicar direto.
  4. `parseNFeXML.ts`: ler `det/prod/rastro` (`nLote`, `qLote`, `dFab`, `dVal`). Um `rastro` → preencher `lote` e `data_validade` do item; vários → dividir o item em linhas por lote (quantidade `qLote`, mesmo preço). Ler `ide/tpNF`, `ide/finNFe`, `protNFe/infProt/cStat`.
  5. `EntryInvoiceForm` (importação): (a) se o documento do destinatário não for de nenhuma empresa ou fazenda do cliente (`companies` e documentos das fazendas) e a nota não for emitida pelo próprio comprador, confirmação "Esta nota é destinada a <nome / documento>, não à sua empresa. Importar mesmo assim?"; (b) `cStat` ausente ou diferente de 100/150 → aviso "XML sem protocolo de autorização da SEFAZ"; (c) `finNFe` 2 ou 4 → recusar a importação como compra ("nota complementar / de devolução: não é compra").
  6. Chave: validar 44 dígitos e dígito verificador (módulo 11) antes de gravar. Migration com índice único parcial `(tenant_id, chave_xml) WHERE chave_xml IS NOT NULL AND btrim(chave_xml) <> ''` (hoje 0 duplicadas) e, em `rpc_registrar_nota_entrada`, `NOTA_DUPLICADA` também pela chave.
  7. Leitura: `readAsArrayBuffer`, ler o `encoding` do prólogo `<?xml ... encoding="...">` e decodificar com `new TextDecoder(encoding)`.
  8. Antes do vínculo por nome, casar `cEAN` (quando diferente de "SEM GTIN") com `produtos.ean`.
- **Critério de aceite:** XML de 40 SC de um produto em kg com embalagem "Saco 25 kg" → item com a embalagem e 1.000 kg no estoque; sem embalagem cadastrada → a nota não sai até informar o fator; XML de vacina com `<rastro>` preenche lote e validade; XML destinado a outro CNPJ pede confirmação; a mesma chave duas vezes é recusada.
- **Esforço:** G — **Confiança:** confirmada no código; o efeito da troca de unidade precisa de teste ao vivo com XML real.

### COM-17 — Retenções da nota de serviço não geram as guias; "Conta de origem" é descartada

- **Severidade:** P1
- **Tipo:** integração
- **Onde:** `src/components/Forms/EntryInvoiceForm.tsx:205-213` (soma das retenções), `:803-809` (enviadas só em nota de serviço), `:2063-2078` ("Conta / Caixa de Origem"); `src/pages/Purchasing/EntryInvoice.tsx:427-447` (títulos ao fornecedor pelo valor líquido; `bank_account_id` não vai no payload); função viva `rpc_registrar_nota_entrada` (grava `iss_retido … inss_retido` na nota e só gera títulos de retenção para o Funrural).
- **Hoje:** numa nota de serviço de R$ 10.000 com ISS de R$ 500 e INSS de R$ 1.100 retidos, o fornecedor recebe título de R$ 8.400 e os R$ 1.600 retidos não viram obrigação em lugar nenhum: o contas a pagar não mostra a guia de ISS nem a de INSS. A conta escolhida em "Conta / Caixa de Origem" é jogada fora.
- **Na fazenda:** serviço de terceiros é frequente (frete de gado, aplicação aérea, terraplenagem, manutenção de trator). Reter e não recolher gera multa e juros e, para o tomador pessoa jurídica, é apropriação indébita.
- **Correção:**
  1. Migration: em `rpc_registrar_nota_entrada`, depois dos títulos do fornecedor, para cada retenção maior que zero chamar `fn_nota_entrada_gerar_titulo` com `p_fornecedor_id = null`, descrição "<Tributo> retido - NF <n> (recolher)" e `p_tipo_retencao`: `'ISS'`; `'IRRF'`; `'CSRF'` (PIS + COFINS + CSLL somados numa guia); `'INSS'`. Vencimento: IRRF, CSRF e INSS no dia 20 do mês seguinte ao da emissão; ISS no dia `coalesce((tenants.settings->>'iss_dia_vencimento')::int, 10)` do mês seguinte. Gerar mesmo com "Gerar financeiro" desmarcado (mesma regra já adotada para o Funrural em `supabase/migrations/20261214180000_*`). Categoria: a de tributos retidos (COM-07).
  2. `rpc_excluir_nota_entrada` já remove todos os títulos com `nota_entrada_id`: conferir no ensaio que remove os de retenção.
  3. Retenção federal só para tomador pessoa jurídica: se `tenant_config_fiscal.tipo_pessoa = 'PF'`, o formulário esconde IRRF, PIS, COFINS, CSLL e INSS (ISS segue a lei municipal, manter) e o servidor recusa esses valores maiores que zero (`RAISE 'RETENCAO_PF: pessoa física não retém tributos federais na contratação de serviço.'`).
  4. "Conta / Caixa de Origem": remover do formulário da nota (a conta é escolhida na baixa, em `financeiro_baixar_titulos`). Se o dono quiser manter, gravar como sugestão numa coluna nova `contas_pagar.conta_prevista_id` e pré-selecionar na baixa; nunca em `conta_bancaria_id`, que o gatilho `fn_titulo_baixado_protegido` trata como a conta da baixa.
- **Critério de aceite:** nota de serviço de R$ 10.000 com ISS R$ 500 e INSS R$ 1.100 → título do fornecedor R$ 8.400 + título ISS R$ 500 (dia 10 do mês seguinte) + título INSS R$ 1.100 (dia 20); excluir a nota remove os três; cliente PF não consegue lançar IRRF.
- **Esforço:** M — **Confiança:** confirmada no código.

### COM-18 — Funrural retido sem saber se o comprador é obrigado, e repartido 1,2 / 0,1 / 0,2 qualquer que seja a alíquota

- **Severidade:** P1
- **Tipo:** regra de negócio
- **Onde:** função viva `rpc_registrar_nota_entrada` (bloco Funrural: confere só se o fornecedor é produtor rural PF; reparte o retido em 12/15, 1/15 e o resto); `src/components/Forms/EntryInvoiceForm.tsx:215-252` e `:324-332` (retenção ligada por padrão); `src/hooks/useConfigFiscal.ts:8-35` (`tipo_pessoa` do cliente existe em `tenant_config_fiscal`; padrão `funrural_retem_compra: true`).
- **Hoje:**
  1. O sistema retém sempre que o fornecedor é produtor rural PF, sem olhar quem compra. Pela Lei 8.212/91 (art. 30), a sub-rogação é da empresa adquirente (e da cooperativa); quando um produtor PF compra de outro produtor PF, quem recolhe é o vendedor. Num cliente PF, o vizinho recebe a menos e o cliente gera guias que não deve.
  2. Com alíquota de 0,2% (produtor que optou por contribuir sobre a folha e só recolhe SENAR na comercialização), o sistema reparte 0,2% em INSS / RAT / SENAR na proporção 12 : 1 : 2: guias com tributo errado.
  3. Sem configuração fiscal preenchida, a retenção já vem ligada.
- **Na fazenda:** boa parte dos clientes é produtor PF comprando bezerro, milho e silagem de vizinho PF. Reter Funrural indevidamente é diferença no pagamento ao vizinho e guia recolhida à toa.
- **Correção:**
  1. Migration: em `rpc_registrar_nota_entrada`, antes do cálculo: `SELECT tipo_pessoa INTO v_tipo_comprador FROM tenant_config_fiscal WHERE tenant_id = p_tenant_id;`. Se `v_aliq > 0` e `coalesce(v_tipo_comprador, '') <> 'PJ'`, `RAISE 'FUNRURAL_COMPRADOR_PF: a retenção do Funrural é obrigação do adquirente pessoa jurídica. Confira o tipo de pessoa em Administração > Configuração fiscal.'`.
  2. Repartição: `v_f_senar := round(v_total * least(v_aliq, 0.2) / 100, 2); v_resto := v_funrural - v_f_senar; v_f_inss := round(v_resto * 12 / 13, 2); v_f_rat := v_resto - v_f_inss;` (1,5% → 1,2 / 0,1 / 0,2; 0,2% → só SENAR). Títulos com valor zero não são gerados (já é assim).
  3. `EntryInvoiceForm.tsx:324-332`: padrão da retenção = `cfgFiscal?.tipo_pessoa === 'PJ' && (cfgFiscal?.funrural_retem_compra ?? true)`. Cliente PF ou sem configuração: caixa desligada e o texto "Cliente pessoa física: o Funrural desta compra é recolhido pelo vendedor".
  4. `useConfigFiscal.ts:34`: padrão `funrural_retem_compra: false`.
  5. Conferir se `rpc_registrar_compra_animais` (Bovinocultura > Compras) retém Funrural e, se retiver, aplicar a mesma regra do item 1 (alinhar com o bloco de Bovinocultura).
- **Critério de aceite:** cliente PF + fornecedor PF → nota sem retenção (o servidor recusa alíquota maior que zero); cliente PJ, alíquota 1,5%, nota de R$ 10.000 → títulos de R$ 120, R$ 10 e R$ 20; alíquota 0,2% → um título SENAR de R$ 20.
- **Esforço:** P — **Confiança:** confirmada no código. A regra tributária (sub-rogação só do adquirente PJ ou cooperativa) deve ser confirmada pelo contador do cliente antes de aplicar.

### COM-19 — Vencimentos das parcelas contados a partir de hoje; prazo do fornecedor não é usado

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** `src/components/Forms/EntryInvoiceForm.tsx:254-274` (`new Date()` + 30 × i), `:2014-2026` (seletor "Condição"); `src/pages/Purchasing/EntryInvoice.tsx:429-438` (à vista vence na data de entrada); `src/components/Forms/PurchaseOrderForm.tsx:268-286` (mesma regra no pedido); colunas vivas `parceiros.condicao_pagamento` e `parceiros.prazo_entrega_dias` (gravadas no cadastro e não lidas pela nota nem pelo pedido).
- **Hoje:** nota emitida em 10/11 e lançada em 08/12 com 3 parcelas vence em 07/01, 06/02 e 08/03 (a partir do lançamento), enquanto os boletos do fornecedor vencem 10/12, 09/01 e 08/02. Sem XML com duplicatas, o vencimento sai errado. A condição padrão do cadastro do fornecedor não pré-preenche nada. "À vista" vence na data de entrada (nota lançada com atraso já nasce vencida, sem aviso). No teste ao vivo de 08/12 o seletor "Condição" não aceitou a troca pela automação; o código (`SearchableSelect` com `onChange` comum, linhas 2018-2025) não mostra defeito: **suspeita** de artefato do teste.
- **Correção:**
  1. Condição como lista de dias, igual na nota, no pedido e na cotação: `À vista [0]`, `7`, `14`, `21`, `28`, `30`, `30/60`, `30/60/90`, `Para a safra (data)`, `Personalizado` (texto "30/45/60" convertido em dias). Substitui "À Vista / Parcelado" + "Parcelas".
  2. `generateInstallments` da nota: base = `formData.issue_date`; vencimento i = base + `dias[i]`; valor dividido igualmente, resto na última. No pedido: base = `delivery_date`.
  3. Ao escolher o fornecedor, pré-selecionar `parceiros.condicao_pagamento` (passar a gravar no cadastro no mesmo formato); com pedido vinculado, a condição do pedido (COM-15) tem prioridade; com duplicatas no XML, as duplicatas têm prioridade (como hoje).
  4. À vista: vencimento = data de emissão; se for anterior a hoje, aviso "o título já nasce vencido".
- **Critério de aceite:** nota emitida em 10/11 com condição 30/60/90 → vencimentos 10/12, 09/01 e 08/02, qualquer que seja o dia do lançamento; fornecedor com condição "28" pré-seleciona 28 dias.
- **Esforço:** P — **Confiança:** confirmada no código (vencimentos); suspeita (seletor "Condição").

### COM-20 — Solicitação: "Empresa / Unidade" e "Safra / Projeto" são decorativos

- **Severidade:** P2
- **Tipo:** decorativo
- **Onde:** `src/components/Forms/PurchaseRequestForm.tsx:181-185` ("Empresa / Unidade Solicitante": `company_id` não é gravado), `:242-250` ("Safra / Projeto" com lista fixa "Safra Soja 2025/26", "Safra Milho Inverno"); `src/pages/Purchasing/PurchaseRequest.tsx:293-301` (payload sem esses campos); não há tabela de safra no banco.
- **Hoje:** os dois campos são escolhidos e descartados; a lista de safras é fixa e de lavoura, num sistema de pecuária. O centro de custo da solicitação é texto livre (`departamento`) e não segue para cotação, pedido e nota.
- **Na fazenda:** na pecuária, a compra se liga a atividade (cria, recria, engorda, confinamento), lote ou pasto; na lavoura, a safra e o talhão. É isso que leva o custo até a atividade.
- **Correção:**
  1. Remover "Empresa / Unidade" (a fazenda vem do contexto, `insertPayload`).
  2. Trocar "Safra / Projeto" por "Destino do gasto" com a lista fechada da nota (`EntryInvoiceForm.tsx:1542-1549`: bovinocultura, lavoura, frota, infra, administrativo), gravada em `departamento`. Com "bovinocultura", seletor opcional de lote pecuário (`solicitacoes_compra.lote_pecuario_id`, coluna nova).
  3. Levar o destino da solicitação para o pedido (`pedidos_compra.centro_custo`, COM-15) e para a nota (pré-preencher `cost_center` ao vincular o pedido).
  4. Safra: só quando existir cadastro de safra (fora deste bloco).
- **Critério de aceite:** solicitação com destino "Bovinocultura" chega à nota com o centro de custo pré-preenchido; nenhum campo do formulário é descartado.
- **Esforço:** P — **Confiança:** confirmada no código.

### COM-21 — Notas: "DIVERGÊNCIAS", aba "Fiscal", dossiê e natureza da operação são decorativos

- **Severidade:** P2
- **Tipo:** decorativo
- **Onde:** `src/pages/Purchasing/EntryInvoice.tsx:127-130` e `:782-796` (estado `showDivergences` que nenhuma consulta lê), `:105`, `:841-850` (aba "Processamento Fiscal" = a mesma lista), `:607-638` (dossiê com 3 linhas fixas, entre elas "Mercadoria conferida e lote gerado"), `:586` (exporta `item.status`, coluna que não existe em `notas_entrada`); `src/components/Forms/EntryInvoiceForm.tsx:1255-1275` (natureza da operação, inclusive "Devolução de Venda" e "Compra para Ativo Imobilizado", não é enviada).
- **Hoje:** o botão alterna "DIVERGÊNCIAS" / "AUDITORIA ATIVA" e nada muda. O dossiê afirma "mercadoria conferida e lote gerado" para qualquer nota. Nota marcada "Devolução de Venda" é lançada como compra (entra estoque e gera contas a pagar); "Ativo Imobilizado" entra no estoque como insumo. A exportação sai com "Status" vazio.
- **Correção:**
  1. DIVERGÊNCIAS: filtrar notas com `divergencias` não nulo (COM-05) ou com diferença entre total e itens maior que R$ 0,05 (visão `vw_notas_entrada_conferencia` com a soma de `notas_entrada_itens.valor_total` + frete + outras − desconto). Enquanto COM-05 não existir, remover o botão.
  2. Aba Fiscal: listar `vw_creditos_fiscais_compras` (já existe) por nota, com impostos destacados e crédito apurável; ou remover a aba.
  3. Dossiê com dados reais: itens (produto, quantidade, depósito, lote, validade), títulos gerados (`contas_pagar` com `nota_entrada_id` e situação), pedido vinculado, divergências aceitas, devoluções (COM-09).
  4. Natureza: remover "Devolução de Venda" (pertence a Vendas); trocar "Compra para Industrialização" por "Compra de insumo agropecuário / uso e consumo" (padrão); gravar em `notas_entrada.natureza_operacao` (coluna nova). "Compra para Ativo Imobilizado" exige itens não estocáveis (`is_storable = false`); o vínculo com patrimônio fica para quando existir esse cadastro.
  5. Exportação: trocar "Status" por "Pedido" (número) e "Títulos" (quantidade e situação).
- **Critério de aceite:** nenhum botão da tela fica sem efeito; o dossiê de uma nota com 2 itens e 3 parcelas mostra os 2 itens e as 3 parcelas reais.
- **Esforço:** M — **Confiança:** confirmada no código.

### COM-22 — Lacunas de Compras diante de um ERP agro de mercado

- **Severidade:** P2
- **Tipo:** lacuna funcional
- **Onde:** ausências conferidas por busca no código e nas tabelas vivas (`contratos_barter` existe, ligada a Vendas).
- **Hoje / Na fazenda:**
  1. **Recebimento físico com classificação**: portaria e balança registram a chegada (peso líquido; para grão, umidade e impureza com desconto) antes da nota; hoje só existe a nota.
  2. **Contrato de fornecimento / compra programada**: sal mineral, ração e milho por contrato anual com entregas parceladas, preço fixo ou indexado; hoje cada entrega é um pedido avulso. Inclui insumo comprado e deixado no fornecedor para retirada (EST-29, item 4).
  3. **Compra pelo consumo previsto**: sugerir compra pelos protocolos sanitários agendados e pela dieta do confinamento, com prazo de entrega do fornecedor (complementa EST-11).
  4. **Orçamento de compras e compromisso de caixa**: orçado por centro de custo / atividade consumido no pedido, e pedidos abertos visíveis no fluxo de caixa projetado do Financeiro.
  5. **Barter / troca por produção**: insumo pago em arrobas ou sacas, ligado ao pedido de compra.
  6. **Compra emergencial** com aprovação posterior e compra por cartão corporativo / adiantamento a funcionário.
  7. **Cotação enviada ao fornecedor** (e-mail, WhatsApp, link) com resposta registrada; hoje o comprador digita as propostas.
  8. **Compra conjunta** (várias fazendas do grupo ou pool de produtores) com rateio por fazenda no mesmo pedido.
- **Correção:** itens de roteiro, nesta ordem de valor para pecuária de corte: 1, 2, 3, 4, 5, 6, 7, 8.
- **Critério de aceite:** a definir item a item quando entrarem no plano.
- **Esforço:** G — **Confiança:** confirmada no código (ausências).

### COM-23 — Integridade: nota, pedido e fornecedor duplicáveis por concorrência; nota de gado lançável como insumo

- **Severidade:** P2
- **Tipo:** defeito
- **Onde:** índices vivos de `notas_entrada`, `pedidos_compra` e `parceiros` (nenhum único além da PK); função viva `rpc_registrar_nota_entrada` (duplicidade checada com `EXISTS`, sem trava); `src/pages/Purchasing/PurchaseOrder.tsx:402-413` (número do pedido checado só no navegador); função viva `rpc_registrar_compra_animais` (insere em `notas_entrada` e checa duplicidade só por fornecedor + número); `src/components/Forms/EntryInvoiceForm.tsx:137-155` e `:1145-1190` (aviso de nota com animais é dispensável e não bloqueia).
- **Hoje:** dois envios simultâneos da mesma nota gravam duas vezes (estoque e títulos em dobro). **Suspeita:** a compra de animais grava a nota sem série/modelo; como `rpc_registrar_nota_entrada` compara `coalesce(modelo_fiscal, '') = '55'`, a mesma NF lançada antes em Bovinocultura não seria reconhecida como duplicada em Notas de Entrada. Nota com gado pode ser lançada aqui como insumo depois de fechar o aviso (o caminho certo é Bovinocultura > Compras).
- **Correção:**
  1. Migration (0 duplicados conferidos em 08/12): índice único `(tenant_id, fornecedor_id, numero_nota, coalesce(serie, ''), coalesce(modelo_fiscal, '55'))` em `notas_entrada`; os índices de chave (COM-16), de número de pedido (COM-15) e de documento de parceiro (COM-13). Em `rpc_registrar_nota_entrada`, capturar `unique_violation` e devolver `NOTA_DUPLICADA`.
  2. Comparar sempre `coalesce(modelo_fiscal, '55')` e `coalesce(serie, '')` na checagem; conferir o que `rpc_registrar_compra_animais` grava nessas colunas e alinhar.
  3. Servidor: recusar item cujo produto tenha `ncm` iniciado por `0102` (bovinos vivos): `RAISE 'ANIMAIS_PELA_BOVINOCULTURA: compra de gado é lançada em Bovinocultura > Compras.'`. No formulário, o aviso vira bloqueio, com o botão para Bovinocultura > Compras.
- **Critério de aceite:** dois envios simultâneos da mesma nota → um grava e o outro recebe "NOTA_DUPLICADA"; NF lançada na compra de animais é recusada em Notas de Entrada; nota com produto de NCM 0102 é recusada.
- **Esforço:** P — **Confiança:** confirmada no código para os índices e a checagem sem trava; suspeita quanto ao modelo gravado pela compra de animais.

### COM-24 — Acabamento de Compras

- **Severidade:** P3
- **Tipo:** defeito
- **Onde / Hoje / Correção (itens independentes):**
  1. `src/pages/Purchasing/PurchaseOrder.tsx:707-719`: a coluna "Parceiro" mostra "Homologado" fixo. Mostrar o status real do fornecedor (`parceiros.status`).
  2. `PurchaseOrder.tsx:250-319`: os quatro indicadores somam só a página carregada (10 linhas) da aba atual; "SLA de Entrega" é % de pedidos recebidos, não recebidos no prazo. Calcular por RPC própria sobre todos os pedidos do período; SLA = notas com `data_entrada <= previsao_entrega` ÷ notas com pedido.
  3. `PurchaseOrder.tsx:553-569` e `src/pages/Purchasing/EntryInvoice.tsx:577-605`: a exportação leva só a página carregada. Exportar com nova consulta, sem `range`, com os mesmos filtros.
  4. `PurchaseOrder.tsx:220-225`: filtro de data compara `created_at` (data e hora) com data sem fuso; filtrar por `data_pedido`.
  5. `EntryInvoice.tsx:116-119`: a nota selecionada fica em `usePersistentState` (rascunho na nuvem; ver EST-27). Usar `useState`.
  6. `src/pages/Purchasing/PurchaseRequest.tsx:174`: lista limitada a 500 sem paginação nem aviso. Paginar no servidor como em Pedidos.
  7. `src/hooks/useApprovalQueue.ts:80-82`: depois de COM-01, Compras deixa de usar o hook; remover se nenhum outro módulo usar.
  8. `src/components/Forms/EntryInvoiceForm.tsx:640`: ícone do aviso com texto corrompido (`'âš ï¸'`). Trocar por `'⚠️'`.
- **Critério de aceite:** cada item verificável na tela correspondente.
- **Esforço:** P (soma) — **Confiança:** confirmada no código.

---

## Integrações

| Ação | Efeito esperado em outro módulo | O que acontece hoje | ID |
|---|---|---|---|
| Lançar nota com itens de estoque | Estoque: entrada no depósito com custo de aquisição completo (itens + frete + seguro + IPI/ST não recuperáveis − desconto), lote e validade | Entra, com frete e desconto rateados; IPI, ST e seguro ficam fora; `custo_total` da movimentação nulo; unidade do XML pode entrar sem conversão; lote e validade do XML não são lidos | COM-06, COM-16, EST-01 |
| Lançar nota com "Gerar financeiro" | Contas a pagar: parcelas com categoria, documento, emissão, vencimentos do fornecedor e numeração de parcela | Parcelas criadas e ligadas por `nota_entrada_id`; sem categoria, documento, emissão e numeração; vencimentos contados de hoje (sem XML) | COM-07, COM-19 |
| Lançar nota (pagamento) → Livro caixa / LCDPR | Lançamento com natureza (custeio/investimento) e número do documento | Sai sem natureza e sem documento | COM-07 |
| Nota de produtor rural PF | Três títulos de Funrural (INSS, RAT, SENAR) a recolher, só quando o comprador é obrigado | Títulos gerados sempre que o fornecedor é PF produtor, mesmo com cliente PF; repartição fixa 12 : 1 : 2 | COM-18 |
| Nota de serviço com retenções | Títulos de ISS, IRRF, CSRF e INSS a recolher | Só reduz o valor ao fornecedor; nenhuma guia nasce | COM-17 |
| Lançar nota → cadastro do produto | `custo_ultima_compra` e `custo_padrao` atualizados | Atualiza; a exclusão devolve ao valor da compra anterior | — |
| Lançar nota contra pedido | Pedido: conferência de preço, quantidade e produto; status recebido / parcial | Status recalculado por quantidade; nenhuma conferência de preço, produto ou excesso | COM-05 |
| Excluir nota | Estorna estoque, remove títulos em aberto, reabre o pedido, preserva compensações e o documento fiscal | Faz os três primeiros; apaga título compensado em parte por adiantamento; não há devolução parcial nem motivo | COM-08, COM-09 |
| Adiantamento ao fornecedor | Aviso na nota e compensação no Financeiro | Aviso exibido na nota; compensação manual no Financeiro (por desenho) | — |
| Estoque abaixo do mínimo | Solicitação de compra com a quantidade de reposição | Ver EST-11 (repõe só até o mínimo, compara saldo da empresa) | EST-11 |
| Solicitação aprovada → Cotação | Todos os itens cotados, só depois da triagem | Só o 1º item; solicitação pendente pode ser cotada e vira "aprovada" | COM-02, COM-03 |
| Cotação contratada → Pedido | Pedido com fornecedor, preço, frete e condição contratados, sem alteração livre | Fornecedor, preço e frete preenchidos e editáveis; condição de pagamento não vai | COM-14, COM-15 |
| Pedido → Central de Aprovações | Alçada por valor imposta no servidor, refeita a cada mudança de valor | Decidida no navegador; edição, erro, API e nota avulsa contornam; aprovar exige `admin_config write` | COM-01 |
| Pedido aberto → Financeiro (previsão de caixa) | Compromisso futuro visível no fluxo de caixa projetado | Pedidos não aparecem no Financeiro (nenhuma leitura de `pedidos_compra` em `src/pages/Finance`) | COM-22 (item 4) |
| Centro de custo da nota → custo da atividade | Custo apropriado à atividade/lote quando o insumo é consumido | Fica só como texto no título; a apropriação depende da saída do estoque | EST-07, COM-20 |
| Nota com bovinos (NCM 0102) | Encaminhar para Bovinocultura > Compras (lote, animais, títulos) | Aviso dispensável; a nota pode ser lançada como insumo | COM-23 |
| Fornecedor bloqueado | Bloqueia cotação, pedido, nota e pagamento | Some dos seletores da tela; o servidor aceita nota e pedido | COM-13 |
| Natureza "Devolução de venda" / "Ativo imobilizado" na nota | Devolução em Vendas; bem no patrimônio | Natureza descartada; lançada como compra de estoque | COM-21 |
| Impostos do XML → Reforma tributária | Créditos em `vw_creditos_fiscais_compras` | Funciona (impostos por nota e por item gravados) | — |

---

## Precisa de teste ao vivo

Usar o tenant QA de Compras e seus três usuários (leitura, operador, aprovador), com dados de teste identificados (prefixo `ZZC`) e limpeza conferida ao final. Para chamadas diretas à API, usar no console do Browser pane o cliente da própria página (`await import('/src/lib/supabase.ts')`) logado como o usuário do teste.

1. **COM-01 — alçada.** Como administrador, criar em Admin > Aprovações a regra "Pedidos de Compra, a partir de R$ 10.000, 1 etapa". Como operador: (a) criar pedido de R$ 15.000 → deve ficar "Aguardando aprovação"; (b) criar pedido de R$ 8.000 → liberado; editar e subir os itens para R$ 12.000 → hoje continua liberado (confirmar); (c) no console, `update pedidos_compra set status='ordered'` no pedido de R$ 15.000 → hoje passa (confirmar); (d) lançar nota avulsa de R$ 20.000 sem pedido → hoje passa. Apagar a regra e os pedidos ao final.
2. **COM-02 — triagem.** Operador cria solicitação; sem aprová-la, abre Cotações > Nova cotação, escolhe a solicitação no seletor e grava com 2 propostas → conferir se a solicitação foi para a aba "Em Cotação" sem decisão registrada.
3. **COM-03 — vários itens.** Solicitação com 3 itens aprovada → Nova cotação a partir dela → conferir que só o 1º item vem preenchido e que, depois do pedido, os outros 2 não aparecem em lugar nenhum.
4. **COM-05 — conferência.** Pedido de 100 kg a R$ 1,00 liberado → Lançar nota, vincular o pedido, mudar para 150 kg a R$ 1,50 e acrescentar um produto fora do pedido → hoje grava e o pedido vira "Recebido" (confirmar). Excluir a nota.
5. **COM-06 — IPI/ST.** Importar um XML real com IPI e ICMS-ST destacados → conferir o toast de divergência e, em Estoque > Movimentações, o custo unitário de entrada (deve faltar IPI + ST).
6. **COM-08 — compensação órfã.** Adiantamento ao fornecedor de R$ 1.000 → lançar nota de R$ 3.000 à vista → em Financeiro, compensar R$ 400 do adiantamento no título → excluir a nota → conferir em `adiantamentos_compensacoes` a linha apontando para título inexistente e o saldo do adiantamento. Estornar a compensação órfã à mão no fim (ou por SQL autorizado pelo dono).
7. **COM-16 — unidade do XML.** XML com item em "SC" (40 sacos) para produto cadastrado em kg com embalagem "Saco 25 kg" → conferir se o item vira "40 kg" sem embalagem e quanto entra no estoque. Repetir com XML de vacina que tenha grupo `<rastro>` e ver se lote e validade vêm vazios.
8. **COM-17 — retenções.** Nota de serviço (modelo 00) de R$ 10.000 com ISS R$ 500 e INSS R$ 1.100 → conferir em Contas a Pagar que só há o título de R$ 8.400.
9. **COM-18 — Funrural com cliente PF.** Em Configuração fiscal, tipo de pessoa = PF → nota de fornecedor produtor rural PF → conferir se a retenção vem ligada e se os 3 títulos nascem. Restaurar a configuração.
10. **COM-19 — vencimentos e seletor "Condição".** Nota com emissão 20 dias atrás, condição "Parcelado", 3 parcelas → conferir que o 1º vencimento é hoje + 30. Trocar "À Vista" ↔ "Parcelado" com cliques reais (não automação) para confirmar ou descartar a suspeita do teste de 08/12.
11. **COM-11 — leitura e fazenda.** Com o usuário de leitura e com um usuário de outro módulo sem Compras: no console, `from('parceiros').select('banco, agencia, conta, chave_pix')` e `from('pedidos_compra').select('*')` → hoje devolvem dados (confirmar). Com usuário restrito a uma fazenda, chamar `rpc_registrar_nota_entrada` com depósito de outra fazenda.
12. **COM-15 — pedidos `canceled`.** Em Pedidos, abas "Em aberto" e "Histórico": conferir que os 6 pedidos com status `canceled` não aparecem (contagem por SQL × tela).
13. **COM-23 — concorrência.** No console, disparar duas chamadas simultâneas de `rpc_registrar_nota_entrada` com o mesmo número/fornecedor (`Promise.all`) → conferir se as duas gravam. Excluir as duas notas.
14. **COM-14 — pedido diferente da cotação.** Gerar pedido a partir de cotação contratada, trocar o preço e o fornecedor e salvar → hoje grava sem aviso (confirmar).

