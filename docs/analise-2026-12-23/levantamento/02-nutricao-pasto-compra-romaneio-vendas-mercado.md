# 02 — Nutrição, pasto, confinamento, compra, romaneios, vendas e mercado

Auditoria somente leitura sobre o código em C:\Saas\src e o retrato atual do banco. Nada foi executado; "confirmado no código" significa que a regra foi lida na definição vigente.

## Nutrição (NUT)

### NUT-01 — P1 — Alterar a data do trato perde centro de custo, lote e animal na saída de estoque

- Evidência (confirmado no código): função `alterar_data_trato`, o INSERT da nova `SAIDA` leva só `tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel, observacao`; o lançamento original (`apply_nutrition_feed`) grava também `centro_custo='bovinocultura'`, `lote_pecuario_id` e `animal_id`.
- Hoje: depois de corrigir a data, o consumo some do DRE filtrado por centro de custo (`financeiro_dre`, filtro `v_cc` sobre `m.centro_custo`) e a saída perde o vínculo com o lote (kardex/rastreabilidade).
- Deveria: mudar a data não pode mudar a classificação do custo.
- Correção: em `alterar_data_trato`, no INSERT da nova SAIDA acrescentar `centro_custo, lote_pecuario_id, animal_id, lote, data_validade` copiados de `m` (`m.centro_custo, m.lote_pecuario_id, m.animal_id`). Migration de saneamento: para SAIDAs com `observacao like 'trato_id:%'` e `centro_custo` nulo, preencher a partir de `tratos.lote_id/animal_id`.
- Como verificar: lançar trato ontem, alterar para anteontem, conferir a linha nova em `movimentacoes_estoque` e o DRE por centro de custo "bovinocultura".

## Confinamento (CONF)

### CONF-01 — P1 — Custo do ciclo segue o lote ATUAL do animal, não o lote onde o custo aconteceu

- Evidência (confirmado no código): `fn_confinamento_fechamento` filtra `COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id` sobre `vw_custo_animal_lancamentos`, embora a view já exponha `l.lote_id` (lote do lançamento). `custo_lotes_lancamentos` faz o mesmo.
- Hoje: boi retirado no meio do ciclo (enfermaria, refugo de cocho) leva todo o trato consumido para o outro lote; boi que entra no meio traz sanidade/trato de outro lote (se dentro das datas). Custo do ciclo, custo/cabeça-dia e custo da @ saem errados.
- Deveria: custo do curral = tudo que foi consumido NO lote do curral entre entrada e saída (centro de custo por fase).
- Correção: em `fn_confinamento_fechamento`, para componentes que não são AQUISICAO trocar o filtro por `l.lote_id = v_c.lote_id AND l.data BETWEEN inicio AND fim` (sem depender do lote atual). AQUISICAO continua pelo conjunto de animais. Aplicar o mesmo em `custo_lotes_lancamentos` (usar `l.lote_id`).
- Como verificar: lote com 10 bois, lançar tratos, mover 2 para outro lote, abrir a prévia de encerramento; o custo de nutrição deve continuar igual à soma de `tratos.valor_total` do lote no período.

### CONF-02 — P1 — Animais vendidos em ciclos anteriores entram na conta do ciclo novo do mesmo lote

- Evidência (confirmado no código): `fn_confinamento_fechamento`: `v_saida` conta todo animal não morto com `lote_id/lote_saida_id` = lote, sem filtro de data; `v_vivos` inclui todo `VENDIDO/ABATIDO` sem romaneio (baixa `ABATE_INTERNO` e `DOACAO` de `rpc_baixar_animal`), só excluindo romaneio anterior ao início.
- Hoje: reaproveitando o lote (nova boiada no mesmo lote, prática comum), `cabecas_saida` gravada no ciclo fica inflada com as boiadas anteriores; arrobas/cabeças inflam quando houve abate interno ou doação antes.
- Deveria: só conta quem estava no lote durante o ciclo.
- Correção: exigir `a.baixa_data IS NULL OR a.baixa_data >= v_c.data_inicio` nos `count(*) FILTER` (ou usar `vw_frota_estadias_lote`, já usada para animal-dias).
- Como verificar: encerrar um ciclo com venda por romaneio, abrir novo ciclo no mesmo lote e rodar a prévia: `cabecas_saida` deve ignorar os vendidos.

### CONF-03 — P1 — Encerramento não mostra o custo da arroba produzida

- Evidência (confirmado no código): `fn_confinamento_fechamento` devolve `custo_total_ciclo` e `arrobas_produzidas`, mas nenhum R$/@; `CheckOutModal.tsx:1008-1023` exibe só custo total e cabeça-dia; o cartão do ciclo arquivado (`ConfinementManagement.tsx:1284`) mostra só as @.
- Deveria: custo da @ produzida é o indicador que decide se o confinamento deu lucro (comparar com o preço da @ de venda).
- Correção: em `fn_confinamento_fechamento` retornar `custo_arroba = custo_total_ciclo / NULLIF(arrobas_produzidas,0)` (incluir na lista removida sem permissão financeira em `previa_` e `encerrar_`); exibir no CheckOutModal, na ficha (`get_confinamento_ficha`) e no histórico.
- Como verificar: encerrar ciclo de teste e conferir a divisão à mão.

- CONF-04 — P2 — Destino "Recria/Pasto" zera `lote_id` de todos os animais (`encerrar_ciclo_confinamento`, `UPDATE animais SET lote_id = NULL`) sem pedir pasto: o gado fica sem lote e sem pasto, fora do trato e da lotação. Pedir pasto de destino e manter o lote. Confirmado.
- CONF-05 — P2 — Editar curral grava direto na tabela (`ConfinementManagement.tsx:264-268`): troca `lote_id`/`data_inicio` sem recalcular `cabecas_entrada` (gatilho só no INSERT). Confirmado.
- CONF-06 — P2 — `get_confinamento_ficha` devolve `custo_alimentacao` e valor de cada trato sem checar permissão financeira nem `exige_fazenda` (a prévia remove custos). Confirmado.
- CONF-07 — P2 — `rpc_soft_delete_confinamento` exclui curral ativo ou encerrado sem checar tratos; a fase dos custos passa a ser lida como RECRIA (`fn_fase_custo_em`). Bloquear exclusão com histórico. Confirmado.
- CONF-08 — P2 — Indicador "custo da @ produzida" do painel (`get_dashboard_custo_arroba_produzida`) soma ganho de pares de pesagem que começam antes da janela, mas custo só dentro dela: com pesagens espaçadas, custo/@ sai subestimado. Ratear o ganho pela fração do intervalo dentro da janela. Confirmado.

## Pastos (PAS)

### PAS-01 — P1 — Etapa de reforma com serviço de terceiro nunca pode ser desfeita

- Evidência (confirmado no código): `desfazer_etapa_reforma_pasto` calcula `v_servico = custo_etapa - insumos - máquina` e, se > 0,01, lança erro "cancele essa conta no Financeiro e depois desfaça". Não há consulta à conta a pagar: depois de cancelá-la o erro se repete para sempre.
- Hoje: etapa lançada errada (quantidade de calcário, p. ex.) fica presa; insumo não volta ao estoque.
- Deveria: estorno simétrico.
- Correção: guardar em `reforma_etapas` o `conta_pagar_id` criado em `register_pasture_renovation_step` (`fn_frota_titulo_grava` com id próprio); em `desfazer_...`, se a conta estiver cancelada/excluída, prosseguir; se estiver pendente, cancelar junto; se paga, bloquear.
- Como verificar: lançar etapa com serviço, cancelar a conta, desfazer a etapa.

- PAS-02 — P2 — Baixa de insumo da reforma não grava `pasto_id` nem `centro_custo` (`register_pasture_renovation_step`) e o desfazer localiza a saída por produto/depósito/quantidade/data. Gravar o id da movimentação na etapa. Confirmado.
- PAS-03 — P2 — Custo de manejo/reforma de pasto não entra no custo do animal nem da @ (`vw_custo_animal_lancamentos` não tem ramo por `pasto_id`, exceto máquina): recria a pasto parece mais barata do que é. Ratear por UA-dia no pasto. Confirmado.
- PAS-04 — P3 — Pasto sem capacidade cadastrada assume 1,0 UA/ha (`get_paddock_lotation_summary`), sem avisar. Carência: `fn_pasto_bloqueio` usa os dias do tenant e `trg_valida_pasto_animal` os do pasto.

## Compra de gado (CPG)

### CPG-01 — P1 — Funrural retido automaticamente também em compra para cria/recria/engorda

- Evidência (código confirmado; enquadramento legal a validar com contador): `rpc_registrar_compra_animais` aplica a retenção só com base em empresa PJ + config ligada + vendedor produtor PF; ignora `finalidade`. `funruralCompra.ts` repete a regra. Base = valor - desconto, INSS 1,3% + SENAR 0,2%.
- Hoje: com a opção ligada, todo boi magro/bezerro/matriz comprado de PF tem 1,5% descontado das parcelas do vendedor.
- Deveria: a Lei 13.606/2018 (art. 25, §12 da Lei 8.212/91) exclui da base do Funrural (INSS/RAT) o animal vendido para reprodução ou criação pecuária entre produtores; o SENAR segue regra própria. Reter indevidamente gera cobrança do vendedor.
- Correção: na RPC e em `calcularRetencaoFunrural`, decidir INSS/RAT pela destinação da compra (abate x cria/recria/engorda/reprodução), com padrão "não reter INSS/RAT" para reposição e SENAR configurável; atualizar o texto de `FiscalSettings.tsx:364-369`.
- Como verificar: compra de recria de PF com a opção ligada; a parcela do vendedor não deve perder o INSS.

- CPG-02 — P2 — GTA não é exigida para registrar chegada/concluir a compra (`rpc_concluir_compra_animais` não consulta `gta_numero`). Animal sem GTA entra no rebanho. Exigir GTA ou justificativa. Confirmado.
- CPG-03 — P3 — Na chegada com acerto de valor ou morte, `valor_compra` passa a ser igual para todos (`round(v_custo_novo / v_vivos_fim,2)`), perdendo o rateio por peso feito no cadastro. Confirmado.

## Romaneios (ROM)

### ROM-01 — P1 — Acerto por animal ou por categoria não vira arroba na nota; contrato a termo fica sem entrega

- Evidência (confirmado no código): `fn_romaneio_item_nota` só usa `@` quando `acerto_base='CARCACA'` e `kg` quando `PESO_VIVO`; para `ANIMAL`, `CATEGORIA` (as duas com `peso_carcaca_kg` gravado), `CABECA` e `VALOR` a unidade é `cab`. `fn_contrato_recalcular_entrega` usa `fn_contrato_converte`, que devolve NULL de `cab` (ou `kg` VIVO) para `@`, e o `SUM` ignora o NULL.
- Hoje: abate liquidado animal a animal ou por categoria (o padrão dos frigoríficos) sai na nota como "N cab" com preço por cabeça; contrato em @ mostra 0 entregue, não encerra e pode estimar multa (`contrato_situacao_entrega`). Nenhum aviso.
- Deveria: sempre que houver carcaça apurada, faturar em @ de carcaça; volume não conversível deve ser apontado.
- Correção: em `fn_romaneio_item_nota`, usar `@` quando `peso_carcaca_kg > 0` para `CARCACA`, `ANIMAL` e `CATEGORIA` (preço = `preco_acerto`); em `fn_contrato_recalcular_entrega` sinalizar itens não conversíveis (retorno/coluna) e a tela do contrato avisar. Recalcular contratos existentes.
- Como verificar: contrato de 100 @, romaneio acertado "por categoria", emitir nota com o contrato: volume entregue deve subir pelas @.

### ROM-02 — P2 — Carência de abate conferida contra "hoje", não contra a data do embarque

- Evidência (confirmado no código): `process_romaneio_embarque` compara `data_manejo + carência >= fn_hoje_tenant()` e a venda usa `fn_animais_em_carencia_abate(..., hoje)`, embora grave `data_embarque` informada.
- Hoje: embarque retroativo aceita animal que estava em carência naquele dia; embarque programado bloqueia animal que já estará livre.
- Deveria: a referência sanitária é a data do embarque/abate (resíduo na carcaça).
- Correção: usar `v_data_emb := COALESCE(formData.data_embarque, hoje)` nas duas checagens. Como verificar: aplicar vermífugo com 30 dias e lançar embarque com data dentro e fora do prazo.

- ROM-03 — P2 — Carência de ingredientes da dieta (aditivo/medicado; `DietForm` avisa `carencia_dias`) não bloqueia embarque: a checagem olha só `sanidade`. Confirmado.
- ROM-04 — P2 — Animal em `EM_EMBARQUE` sai do trato e da lotação assim que o romaneio é criado, mesmo que o caminhão saia dias depois (`fn_trato_animais_do_lote`, `get_paddock_lotation_summary` só ATIVO/QUARENTENA): o consumo dele é rateado nos outros. Confirmado.
- ROM-05 — P2 — Nota de saída pela tela só lista romaneio já acertado (`OutputInvoiceForm.tsx:229-236`); a NF que acompanha o transporte não tem lugar para registro no embarque nem para complementar após o acerto. Confirmado.
- ROM-06 — P3 — `estornar_conclusao_romaneio` não limpa `funrural_base`, `cabecas_abatidas`, divergência, `romaneio_acerto_categorias/ajustes` nem os campos por animal; ficam dados do acerto estornado. Confirmado.

## Vendas (VEN)

- VEN-01 — P2 — Pedido faturado continua editável: `atualizar_pedido_venda` regrava cabeçalho e itens sem checar nota ativa, e o formulário oferece "Cancelado" para pedido entregue (`SalesOrderForm.tsx:399-405`); NF, título e comissão ficam como estavam. Bloquear itens/valor/status quando houver nota não cancelada. Confirmado.
- VEN-02 — P2 — Acerto de romaneio não puxa o preço fixado do contrato a termo (romaneio não tem `contrato_id`; o vínculo só existe na nota). Risco de acertar em preço diferente do contratado sem alerta. Confirmado.
- VEN-03 — P3 — Venda por nota sem romaneio só barra gado quando o produto tem NCM 0102 (`registrar_nota_saida`); produto "boi" sem NCM passa sem baixar animal. Confirmado.

## Mercado (MER)

### MER-01 — P1 — Coleta do indicador CEPEA ligada por padrão, sem exigir licença de uso comercial

- Evidência (código confirmado; termo de uso a validar juridicamente): `supabase/functions/cepea-widget-scraper/index.ts` lê o widget público e extrai os valores; `fn_mercado_coleta_ativa` devolve `true` quando não há configuração; o número da licença em `FonteCotacoesCard.tsx` é informativo e não condiciona a coleta.
- Hoje: o SaaS pago grava e redistribui o indicador a todos os clientes mesmo "sem licença registrada".
- Deveria: os indicadores CEPEA/ESALQ são divulgados com restrição a uso comercial; vender o produto assim expõe a notificação.
- Correção: default `false` em `fn_mercado_coleta_ativa`; ligar só com licença preenchida e válida (mesma regra na Edge Function); obter autorização do CEPEA ou fonte licenciada antes de vender. Sem coleta, as telas já aceitam preço lançado pelo cliente.
- Como verificar: instalação limpa, rodar a coleta sem licença: nada deve entrar em `market_quotes`.

- MER-02 — P2 — Ajustes e encerramento de hedge não geram lançamento nem entram no DRE/caixa (só `hedge_*` referenciam `hedge_ajustes`): o dinheiro da corretora fica fora do resultado. Oferecer título/movimento por ajuste ou no encerramento. Confirmado.

## Outros P2 de nutrição

- NUT-02 — P2 — Trato lançado sem sinal é enviado com `confirmar_desvio`/`confirmar_ms` = true (`offlineJobHandlers.ts:293-303`): erro de digitação no campo passa sem a trava de 30% e de 3,5% do PV; só fica a marca em `tratos.desvio`. Validar no aparelho antes de enfileirar e avisar o gestor. Confirmado.
- NUT-03 — P3 — Trato retroativo confere o saldo de hoje, não o da data (`apply_nutrition_feed`). Confirmado.

## Integrações verificadas

| Cadeia                                                                                        | Situação                               |
| --------------------------------------------------------------------------------------------- | -------------------------------------- |
| Trato -> estoque (saída a custo médio) -> `custos_animal`                                     | ok                                     |
| Estorno de trato (devolve estoque ao lote de origem, apaga custo)                             | ok                                     |
| Alteração de data do trato -> estoque/DRE                                                     | falha (NUT-01)                         |
| Custo do animal sem dupla contagem (compra, nota de insumo, trato fora do rateio de despesas) | ok                                     |
| Custo do ciclo de confinamento por lote                                                       | falha (CONF-01, CONF-02)               |
| Manejo de pasto -> estoque, carência e estorno                                                | ok                                     |
| Reforma de pasto -> estorno                                                                   | falha com serviço de terceiro (PAS-01) |
| Compra -> animais, pesagens, nota, contas a pagar (transação única)                           | ok                                     |
| Chegada com acerto -> parcelas, Funrural, lote, nota                                          | ok                                     |
| Cancelar compra (bloqueia pago, baixa parcial e animal com histórico)                         | ok                                     |
| Romaneio -> baixa dos animais -> conta a receber -> acerto                                    | ok                                     |
| Estornar conclusão do romaneio (exige título sem recebimento e sem nota)                      | ok (resíduos em ROM-06)                |
| Acerto -> nota de saída -> entrega do contrato                                                | falha por animal/categoria (ROM-01)    |
| Nota de saída -> estoque, contas a receber, comissão, frete, e cancelamento                   | ok                                     |
| Pedido faturado x edição do pedido                                                            | falha (VEN-01)                         |
| Hedge -> financeiro                                                                           | ausente (MER-02)                       |

## Pontos fortes a preservar

- Trato atômico e idempotente, com baixa por ingrediente, rateio por peso metabólico, travas de plausibilidade e estorno com snapshot.
- Previsto em matéria natural a partir de consumo em % PV de MS e leitura de cocho; MS/PB/NDT calculados pelos insumos.
- Embarque com GTA única e com validade, carência de abate e bloqueio sanitário com justificativa auditada.
- Acerto de abate completo (carcaça, categoria, animal, peso vivo, cabeça), faixa de rendimento e divergência de cabeças.
- Compra com negociação por @/kg/cabeça, quebra combinada, morte no transporte e parcelas recalculadas na chegada.
- Pasto com carência química, status de reforma e proteção de lote/pasto só pelas ações com histórico.

## Testes ao vivo sugeridos

1. Trato ontem -> alterar data -> DRE por centro de custo (NUT-01).
2. Confinamento: tratar, mover 2 bois, prévia de encerramento (CONF-01).
3. Reforma com serviço de terceiro: cancelar a conta e desfazer a etapa (PAS-01).
4. Romaneio por categoria + nota com contrato em @ (ROM-01).
5. Compra de recria de PF com Funrural ligado (CPG-01).
6. Editar e cancelar pedido já faturado (VEN-01).
