# Análise 04 — Financeiro e Vendas (Tauze ERP)

Data: 2026-12-18. Escopo: `src/pages/Finance`, `src/pages/Sales`, `routes/FinanceiroRoutes.tsx`, `routes/VendasRoutes.tsx` e as RPCs/gatilhos em `supabase/migrations`. Somente leitura, a partir do código atual (histórico de revisões ignorado).

Método e limites: li as definições VIVAS mais recentes das funções (as migrations "pct40 linha de base" e as pct35b/pct38 reescrevem as anteriores) e os trechos de tela que decidem regra. Não fiz teste ao vivo. Telas muito grandes (ClientManagement, Contracts, ContractExecutionModal, CreditoRural, Adiantamentos, CashFlow) foram lidas por amostragem de regras, não linha a linha. O que não vi está marcado como "não verificado".

Abreviações das migrations (pasta `C:\Saas\supabase\migrations`):
- M-NOTA = `20270403250000_pct35b_nota_comissao_frete_documento.sql`
- M-BASE = `20270408300000_pct40_linha_de_base_funcoes_p1.sql`
- M-DRE = `20270322100000_pct27_credito_rural_fin11.sql`
- M-BAIXA = `20261218140000_titulos_baixas_parciais.sql`

---

## 1. Visão do que existe

### Financeiro (rotas em `routes/FinanceiroRoutes.tsx`)
| Rota | Tela | O que faz de fato |
|---|---|---|
| `intelligence` | FinanceIntelligenceHub | Painel (saldo consolidado via `get_banking_consolidated_balance`, indicadores no servidor). |
| `contas` | BankAccounts (1602 linhas) | Cadastro de contas/caixa, saldo inicial protegido por gatilho, ajuste de saldo com motivo (`financeiro_ajustar_saldo_conta`), transferência entre contas e estorno (`TransferenciaPanel`), livro-caixa (`LivroCaixaPanel`). |
| `fluxo` | CashFlow (1167) | Realizado = movimentos do extrato; previsto = títulos PENDENTE por vencimento (atrasado entra "hoje"); projeção de vendas de gado por lote (`financeiro_projecao_vendas`). RPC `financeiro_fluxo_caixa` (M-DRE, fim do arquivo). |
| `pagar` | AccountsPayable | Lançamento (à vista/a prazo, parcelado DIVIDIR/REPETIR até 120x, `financeiro_criar_parcelado_idem`), alçada de aprovação imposta no servidor, baixa (parcial/total/lote), estorno, anexos (boleto/NF/comprovante), rateio por lote (`RatearLotesPanel`), centro de custo, aging. |
| `receber` | AccountsReceivable (887) | Mesmo motor de títulos para recebimentos; baixa parcial, estorno, carteira por idade (`CarteiraIdadePanel`). |
| `adiantamentos` | Adiantamentos (847) | Adiantamento de cliente/fornecedor, compensação contra título, estorno, cancelamento; entra na posição do cliente e no limite de crédito. |
| `conciliacao` | BankReconciliation + ConciliacaoPanels | Importa OFX/CSV (`extratoParser.ts`), chave anti-duplicidade (FITID ou data|valor|descrição|ocorrência), concilia com título, vários títulos, movimento existente ou cria lançamento novo, ignora, desfaz, confronta saldo do extrato. |
| `dre` | Dre | DRE gerencial competência x caixa, mês a mês, por fazenda e centro de custo; "DRE econômico" (depreciação de máquinas + variação do valor do rebanho) só em competência. Painel "sem categoria" e resultado por centro. |
| `credito-rural` | CreditoRural (923) | Contratação de financiamento (gera parcelas em contas a pagar com `valor_juros`), edição, liquidação, cancelamento. |
| `lcdpr` | LCDPRPage (1950) + LCDPRTerceiros | Livro caixa digital: cadastro (declarante, imóveis, terceiros, contas), importação das baixas em dinheiro do ano (uma linha por baixa), sincronização (novo/divergente/órfão), lançamento manual, validação e geração do arquivo. |

Motor de títulos (coração do Financeiro): `contas_pagar`/`contas_receber` + livro `titulos_baixas` (M-BAIXA). `valor_original` = cheio; `valor_total` = SALDO enquanto PENDENTE; `valor_pago` = principal + desconto + compensação; tudo recalculado por `fn_titulo_recalcula_baixas` (M-BAIXA:52-105). Baixa em `financeiro_baixar_parcial` (M-BASE:1055) grava movimento bancário + saldo da conta + linha do livro na mesma transação, bloqueia data futura, exige conta e motivo no estorno (mín. 5 caracteres). Fechamento de período vale para títulos, notas, romaneios, frota e movimentos (por competência e por data de baixa; período da fazenda tem precedência: `20261218110000_periodo_fechado_por_competencia_e_caixa.sql:16`).

### Vendas (rotas em `routes/VendasRoutes.tsx`)
| Rota | Tela | O que faz de fato |
|---|---|---|
| `dashboard` | SalesDashboard (812) | Indicadores (`get_sales_performance`), carteira, hedge (`vw_hedge_posicoes`), alertas de mercado, cronograma de contratos. |
| `parceiros` | ClientManagement (1788) | Cadastro de clientes/fornecedores, limite de crédito, bloqueio, LGPD (exportar, anonimizar, consentimento). |
| `pedido` | SalesOrders (lista + Kanban) | Pedido com itens (`criar_pedido_venda`/`atualizar_pedido_venda`), alçada por valor, comissionado, vínculo com contrato. |
| `contrato` | Contracts + ContractExecutionModal (1591) | Contratos (venda de gado futuro, grãos, barter, arrendamento, hedge, serviço), preço fixo/a fixar/bolsa, janela de entrega, tolerância, multa, base do preço (carcaça/vivo/cabeça), aprovação por alçada, execução (entregas e fixações), barter, simulador de hedge. |
| `notas` | Invoices (1444) + OutputInvoiceForm + NotaDocumentoModais | Registro de nota de saída (produtos ou romaneio), parcelas, retenções, Funrural, frete, chave de acesso/CFOP de documento emitido fora, cancelamento interno, devolução, margem do romaneio. |

Venda de animais acontece no módulo Bovinocultura (romaneio → chegada → acerto), e o Financeiro/Vendas consome: acerto (`registrar_acerto_romaneio`, M-BASE:~1950-2480) calcula bruto por CARCAÇA (@=15 kg), PESO_VIVO (arroba viva =30 kg só informativa), CABEÇA, CATEGORIA, ANIMAL ou VALOR fechado; soma bonificações/descontos em linhas nomeadas, Funrural conferido contra a Configuração fiscal, checa rendimento plausível 35-70% e divergência de cabeças; cria/atualiza UM título a receber líquido e baixa os animais.

---

## 2. Achados

Severidade: P0 bloqueia venda do SaaS; P1 erro de regra/risco fiscal-financeiro real; P2 lacuna relevante; P3 melhoria.

### FIN-01 (P0 produto) — Não existe emissão de NF-e/NFP-e; "nota de saída" é registro interno
- Evidência: `cancelar_nota_saida` trata `estado_fiscal` INTERNA e diz "cancelamento é feito por evento na SEFAZ" para nota com documento (`20270403280000_pct35b_cancelar_nota_recusa_devolucao.sql`, trecho "Nota com documento fiscal"); `Invoices.tsx:710,839,1096` ("sem transmissão à SEFAZ", "SEFAZ ainda não está integrada"); nenhum emissor/provedor no código (busca por sefaz/focus/plugnotas/enotas só acha textos). A landing é honesta (`LandingPage/components/FAQSection.tsx:34`).
- Impacto: o produtor precisa emitir a nota em outro sistema e digitar de novo (chave, número, valores). É o maior atrito diário e o maior argumento de comparação com concorrentes (ex.: ERPs rurais que emitem NF-e do produtor). Dupla digitação gera divergência (o sistema já cria o aviso `aviso_divergencia`, M-NOTA/PCT-38).
- Correção: integrar provedor de emissão (API de NF-e/NFP-e) por tenant (certificado A1 em cofre, ambiente homologação/produção), fluxo: pedido/romaneio → pré-visualização → transmitir → gravar `chave_acesso`, `data_autorizacao`, protocolo, XML/DANFE no Storage; cancelamento e carta de correção como eventos (`notas_saida_eventos` já existe). Regra exata: nota com `estado_fiscal` AUTORIZADA nunca é editável nem excluível; só evento.
- Aceite: emitir em homologação uma NF-e de venda de gado (CFOP 5.101/6.101 conforme UF) a partir de um romaneio concluído com GTA; chave de 44 dígitos válida gravada; XML baixável; cancelar dentro do prazo gera evento e estorna títulos/estoque como hoje.

### FIN-02 (P1) — LCDPR importa o recebimento LÍQUIDO; Funrural/retenções não aparecem no livro
- Evidência: `grep -i funrural` em `src/pages/Finance/LCDPR` não retorna nada. A importação usa `valor_movimento` da baixa em dinheiro (`lcdprBaixas.ts:41`) e o título do acerto nasce líquido de Funrural (`registrar_acerto_romaneio`: `v_liquido := v_bruto + v_bonus - v_desc - v_funrural`, M-BASE:2272). Logo a receita do livro sai menor que a venda e o Funrural retido não vira despesa dedutível.
- Impacto: receita bruta e despesa subdeclaradas; base do resultado da atividade rural fica igual (líquido), mas a receita bruta (limite de obrigatoriedade, comparação com NF do produtor e com a DIRPF) diverge da nota. Recomendo validar a regra de apresentação com o contador do cliente antes de fixar, mas o sistema precisa ao menos oferecer a opção.
- Correção: na importação, quando o título de origem tem Funrural/retenção (romaneio: `valor_funrural`; nota: `funrural_retido` + retenções), gerar duas linhas na data da baixa: receita pelo valor BRUTO recebido+retido e despesa "Funrural/Senar retido" (natureza de despesa de contribuição) com participante = comprador. Parametrizar em `tenant_config_fiscal` (`lcdpr_retencao_modo`: LIQUIDO | BRUTO_E_DESPESA), padrão a confirmar com contador.
- Aceite: acerto bruto 100.000, Funrural 1.500, recebido 98.500 → LCDPR mostra receita 100.000 e despesa 1.500 (modo BRUTO_E_DESPESA) ou receita 98.500 (modo LIQUIDO), conforme config; soma mensal bate com o DRE (que já mostra bruto e dedução, M-DRE).

### FIN-03 (P1) — Venda de gado (romaneio) não tem comissão de corretor/comissionado
- Evidência: em `registrar_nota_saida` a comissão só nasce se `v_pedido IS NOT NULL AND v_romaneio IS NULL` (M-NOTA:272); o acerto não tem campo de comissão (busca "comiss" em M-BASE não retorna nada na função de acerto; telas de romaneio também não).
- Impacto: boi gordo com corretor é prática corrente (1% a 2% sobre o valor). A despesa fica fora do contas a pagar, do DRE e da margem por lote; vai para planilha ou lançamento manual sem vínculo.
- Correção: no acerto aceitar `comissionado_id` e `comissao_percentual` (ou valor); criar `contas_pagar` "Comissão x% - Romaneio COD" categoria "Comissões sobre Vendas", vencimento = vencimento do acerto, vinculada ao `romaneio_id`; refazer/cancelar junto com o acerto (`estornar acerto` já limpa título); entrar em `margem_romaneio`.
- Aceite: acerto de 100.000 com 1,5% gera pagar de 1.500 vinculado; refazer acerto atualiza o valor; DRE e margem do lote mostram a comissão.

### FIN-04 (P1) — Cláusulas do contrato (rendimento mínimo, praça, categoria, tolerância) são só cadastro; o acerto não as aplica
- Evidência: `rendimento_minimo_pct` só aparece na migration que cria a coluna e no formulário (`ContractForm.tsx:520-527`; `20270321100000_pct26_contrato_pedido_hedge.sql:24,37,98`); nenhuma função (incluindo o acerto, M-BASE:2078-2300) lê a coluna. A multa existe só como cálculo informativo (`20270407130000_pct26c_multa_fora_da_faixa.sql:49`) sem gerar título.
- Impacto: o frigorífico desconta quando o rendimento fica abaixo do contratado; o sistema aceita qualquer rendimento entre 35-70% sem alertar a diferença contra o contrato nem sugerir o desconto.
- Correção: no acerto, se o romaneio/nota está ligado a contrato com `rendimento_minimo_pct`, comparar `v_rend` e exibir alerta "abaixo do contrato em x pontos" com sugestão de desconto (@ × preço × diferença) que o usuário aceita/edita; se multa vencida com saldo, oferecer gerar título de multa (a pagar ou a receber conforme parte).
- Aceite: contrato com 52% mínimo e acerto com 50,5% mostra aviso; aceitar cria linha de desconto nomeada "Rendimento abaixo do contrato".

### FIN-05 (P1) — Uma única permissão `financeiro:write` faz tudo (baixar, estornar, ajustar saldo, transferir, crédito rural)
- Evidência: `financeiro_baixar_parcial` (M-BASE:1055), `financeiro_estornar_baixa`, `financeiro_ajustar_saldo_conta` (M-BASE, checa só `fn_pode_modulo('financeiro','write')`), `financeiro_transferir`. A alçada do contas a pagar só atua no LANÇAMENTO (`20261221130000_pct04_alcada_contas_pagar_no_servidor.sql:1,30`), não no pagamento.
- Impacto: quem lança, aprova (se tiver alçada), paga e ajusta o saldo para "fechar" a conta é a mesma pessoa; sem trilha de segregação de funções, sem limite diário de pagamento. É risco de fraude interna típico em fazenda com administrador + financeiro.
- Correção: separar capacidades `financeiro:baixar`, `financeiro:estornar`, `financeiro:ajustar_saldo`, `financeiro:transferir`; ajuste de saldo e estorno em período fechado exigem papel "controller"; opção por tenant "quem lançou não baixa" (comparar `created_by` do título com `auth.uid()`); alçada também na baixa (valor acima de X exige 2º usuário).
- Aceite: perfil com só `baixar` não consegue ajustar saldo (42501); com regra ativa, o criador do título recebe erro ao baixá-lo.

### FIN-06 (P1) — Servidor não confere parcelas x valor líquido da nota e engole falha do pedido automático
- Evidência: em `registrar_nota_saida` o único cálculo sobre `p_titulos` é a soma das parcelas a prazo para o crédito (M-NOTA:150-151); não há comparação da soma com `valor_liquido`/`valor_total - funrural`. A conferência existe só na tela (`OutputInvoiceForm.tsx:507`). O pedido gerado do romaneio está num bloco `EXCEPTION WHEN OTHERS THEN v_pedido := NULL` (M-NOTA:215-217): qualquer erro (permissão, numeração, constraint) some sem aviso, e a nota segue "sem pedido".
- Impacto: chamada por outro cliente/importação grava títulos que não fecham com a nota; diferença silenciosa no contas a receber e na DRE (a DRE usa o valor da nota, M-DRE `nota`). A cadeia Pedido→Nota→Título quebra sem alarme.
- Correção: no servidor, `abs(sum(p_titulos.valor_total) - (valor_total - retenções - funrural_retido)) <= 0.01` senão `RAISE 'PARCELAS_DIFEREM'`; trocar `WHEN OTHERS` por captura de SQLSTATE específico e devolver `pedido_gerado=false` + `motivo` no JSON.
- Aceite: RPC com parcelas somando 1 centavo a mais recusa; falha do pedido aparece como aviso na tela de notas.

### FIN-07 (P2) — Juros, multa e mora são digitados; não há cálculo nem parâmetro
- Evidência: `BatchLiquidationModal.tsx:281-304` (campos manuais "Juros / multa (R$)" e "Desconto (R$)"); `financeiro_baixar_parcial` só recebe valores. Nenhum parâmetro de multa % e juros % a.m. por tenant/cliente/fornecedor.
- Impacto: baixa de título atrasado exige cálculo externo; recebimento de cliente em atraso sai sem juros por esquecimento; o DRE (`Juros e multas recebidos/pagos`, M-DRE `baixa`) fica subestimado.
- Correção: `tenant_config_fiscal` (ou `config_financeira`): `multa_pct` (padrão 2), `juros_mes_pct` (padrão 1), `dias_carencia`. No modal, botão "Calcular encargos" = principal × multa% + principal × juros%/30 × dias de atraso (pro rata die), editável.
- Aceite: título 10.000 vencido há 15 dias sugere 200 + 50 = 250; valor sugerido é editável e grava em `juros_multa`.

### FIN-08 (P2) — Acerto de venda de gado cria UM título; sem parcelas, sem "à vista + saldo", sem split
- Evidência: M-BASE:2305-2420 ("Conta a receber"): um `contas_receber` por romaneio com um `data_vencimento`.
- Impacto: venda a prazo para pecuarista (30/60/90, entrada + saldo) e acertos parciais (frigorífico paga parte e retém o resto até a conferência) precisam de lançamentos manuais; o título principal fica com valor inteiro e baixa parcial é o único caminho.
- Correção: aceitar `p_acerto.parcelas` (lista data/valor ou nº + intervalo), gerando N títulos ligados ao romaneio (`grupo_parcelas`), com Funrural retido descontado na 1ª parcela (ou rateado, conforme a retenção real).
- Aceite: acerto com 3 parcelas gera 3 títulos que somam o líquido; refazer acerto recria/atualiza as não baixadas e recusa se alguma estiver recebida (regra atual de M-BASE:2313).

### FIN-09 (P2) — Pedido de venda vira "entregue" na primeira nota, sem faturamento parcial
- Evidência: `registrar_nota_saida` faz `UPDATE pedidos_venda SET status='delivered' WHERE status='pending'` para qualquer nota (M-NOTA:296-298). A recalculagem por quantidade (`fn_pedido_recalcula_status`) existe só para compras (`20261221700000_pct06_alcadas_no_servidor.sql`, tabela `pedidos_compra`).
- Impacto: pedido de 1.000 sacas faturado em 3 cargas some do aberto após a primeira; "carteira a entregar" e o dashboard ficam errados; contrato recebe volume pelas notas (correto), mas o pedido não.
- Correção: status `partial` com cálculo `sum(itens da notas)` x `pedidos_venda_itens.quantidade`, igual ao de compras; entregue só quando todas as linhas atingem a quantidade (tolerância do contrato).
- Aceite: pedido 1.000 + nota 400 → "Parcial 40%"; nota 600 → "Entregue".

### FIN-10 (P2) — Painel de Vendas mistura bruto e líquido, não tem período e chama "carteira" o que inclui o já entregue
- Evidência: `get_sales_performance` (`20270401130000_pct38_vendas_projecao_e_guarda_apropriacao.sql:40-60`): faturamento = pedidos `delivered` (valor bruto da nota) + romaneios sem pedido por `valor_liquido`; carteira = TODOS os pedidos não cancelados (inclui entregues); ticket = carteira/volume; sem parâmetro de data.
- Impacto: indicador comparável só no acumulado histórico; "carteira" e "ticket" enganam; venda de gado com pedido gerado entra bruto e sem pedido entra líquido.
- Correção: parâmetros `p_inicio/p_fim`; carteira = pendentes (e parciais) apenas; faturamento sempre pelo mesmo critério (bruto, com linha "deduções" separada) e por data de emissão da nota/acerto, não por status.
- Aceite: mês corrente mostra faturamento igual à soma das notas autorizadas do mês; carteira = soma dos pedidos pendentes.

### FIN-11 (P2) — Crédito do cliente não bloqueia inadimplente e não vale para venda de gado
- Evidência: `verificar_credito_cliente` devolve `vencido` mas `excede` só compara limite (`20270401100000_pct38_fuso_e_definicao_de_rebanho.sql`, bloco `verificar_credito_cliente`); em `registrar_nota_saida` a checagem só roda quando `v_romaneio IS NULL` (M-NOTA:152); `validar_cliente_para_venda` só bloqueia status BLOQUEADO manual.
- Impacto: cliente com título vencido há 90 dias continua comprando a prazo; venda de gado a prazo a terceiro (não frigorífico) não passa por limite.
- Correção: parâmetro `bloqueia_inadimplente_dias` (padrão 30): se `vencido > 0` há mais que isso, recusar venda a prazo com mensagem, liberável por perfil gerente (registro em auditoria); aplicar também no acerto quando houver vencimento futuro.
- Aceite: cliente com R$ 5 mil vencidos há 45 dias é recusado a prazo e aceito à vista; liberação gera evento de auditoria.

### FIN-12 (P2) — DRE e margem por lote usam custos diferentes; animal nascido na fazenda tem custo zero
- Evidência: DRE competência, CTE `bicho`: `COALESCE(a.valor_compra, 0)` como "Compra dos animais vendidos" (M-DRE:529-531); a margem do romaneio usa custo completo (`margem_romaneio`, `20261212160000_margem_romaneio_completa.sql`). A fase econômica falha em silêncio: `Dre.tsx:74-86` retorna `[]` em erro e o DRE aparece sem depreciação/variação do rebanho, sem aviso.
- Impacto: o mesmo lote mostra lucro diferente no DRE e na margem (despesas entram por competência no DRE; no lote, capitalizadas); recria/cria (bezerro nascido) mostra margem de 100%; usuário confia numa DRE incompleta sem saber.
- Correção: (a) mostrar na DRE um quadro de reconciliação "resultado DRE x margem dos lotes vendidos" com a diferença explicada (estoque de animais/capitalização); (b) valor de entrada para nascidos = custo de formação do bezerro (parâmetro por fazenda ou rateio de custos de cria) ao entrar no estoque; (c) exibir faixa de aviso quando `financeiro_dre_economico` falhar.
- Aceite: DRE com erro na RPC econômica mostra aviso visível; animal nascido vendido gera custo > 0 conforme parâmetro.

### FIN-13 (P2) — Comissão calculada sobre o bruto da nota, vence na 1ª parcela e não acompanha o recebimento
- Evidência: M-NOTA:274-283: `v_vcom := valor_total × pct / 100`, vencimento = `min(data_vencimento)` dos títulos a receber.
- Impacto: em venda a prazo o produtor paga comissão antes de receber; comissão ignora retenções e devoluções (há `20270419100000_pct35c_devolucao_acerta_comissao.sql`, parcial).
- Correção: opção por pedido "comissão: na emissão | proporcional ao recebimento"; no modo proporcional gerar uma parcela de comissão por parcela da nota, vencendo junto.
- Aceite: nota em 3x gera 3 comissões com os mesmos vencimentos.

### FIN-14 (P2) — Contas a pagar sem recorrência, sem leitura de boleto, sem renegociação/prorrogação
- Evidência: `ContaPagarCampos.tsx` só tem forma (Boleto etc.), parcelas e vencimento; modo REPETIR existe mas é por quantidade fixa (`financeiro_criar_parcelado`, `20261213120000_financeiro_regras_de_fazenda.sql:22-110`, intervalo sempre mensal por `make_interval(months => i-1)`); nenhum campo de linha digitável/código de barras/PIX em AP; nenhuma ação de prorrogar/renegociar título (alterar vencimento deixa histórico? não verificado).
- Impacto: despesas fixas (energia, arrendamento, folha, mensalidade) exigem relançamento; pagar boleto é copiar dados do PDF; pagamento em dia 30/60/90 por dias corridos não cabe.
- Correção: cadastro de "contas recorrentes" (periodicidade, dia, até quando, reajuste) com geração antecipada de 3 meses; campo `linha_digitavel` com validação do DV (o código de leitura já foi usado em notas de compra de outro módulo: não verificado onde); intervalo em dias/semanas além de meses; ação "Prorrogar" com motivo gravando em auditoria e opção de juros.
- Aceite: recorrência de energia cria a próxima parcela automaticamente; boleto digitado com DV errado é recusado.

### FIN-15 (P2) — Contas a receber sem cobrança (régua, boleto/PIX, avisos)
- Evidência: `AccountsReceivable.tsx` oferece baixa, estorno, edição, cancelamento, anexos; não há envio de cobrança, geração de boleto/PIX, WhatsApp/e-mail de vencimento. (`ChargeForm.tsx` é cobrança do próprio SaaS no Admin, não do cliente do produtor.)
- Impacto: o aging existe mas a ação que reduz inadimplência não; peso comercial para o plano pago.
- Correção: régua configurável (D-3, D+1, D+7) com e-mail/WhatsApp usando modelo; "copiar mensagem de cobrança" na linha; opção futura de emissão de boleto/PIX por parceiro bancário.
- Aceite: título vencido há 1 dia dispara mensagem à fila de envio e registra no histórico do título.

### FIN-16 (P2) — Conciliação só por arquivo OFX/CSV
- Evidência: `BankReconciliation.tsx:587` (`accept=".ofx,.csv,.txt"`); `extratoParser.ts` só OFX/CSV. Sem Open Finance, sem CNAB de retorno, sem sugestão automática por regras aprendidas (as ações são manuais por linha).
- Impacto: trabalho manual diário; produtor raramente exporta OFX.
- Correção: regras de conciliação ("descrição contém X → categoria/fornecedor Y"), sugestão por valor+data (±3 dias) com 1 clique "aceitar todas as sugestões", e conector Open Finance (ou agregador) por conta.
- Aceite: extrato com 50 linhas e 30 correspondências por valor/data mostra 30 sugestões aceitáveis em lote.

### FIN-17 (P3) — LCDPR: código do imóvel por posição, importação manual, sem trava após a entrega
- Evidência: `lcdprMapeamento.ts:123` (código = índice da fazenda ordenada por `created_at`); conta fora do cadastro vira 999 (`lcdprMapeamento.ts:254-260`); sincronização é ação do usuário (`lcdprSincronizacao.ts`).
- Impacto: excluir uma fazenda renumera as seguintes entre anos; livro de ano entregue pode ser alterado por estorno posterior sem alerta.
- Correção: persistir `lcdpr_cod_imovel` imutável na fazenda; ao fechar/entregar o ano gravar um "selo" (hash + data) e alertar divergência do Financeiro com o selo.
- Aceite: remover fazenda não altera o código das demais; estorno após o selo gera alerta "LCDPR 2026 entregue difere do Financeiro".

### FIN-18 (P3) — Baixa não valida saldo/limite da conta; conta de outra fazenda aceita
- Evidência: `financeiro_baixar_parcial` (M-BASE:1055-1145) valida conta do tenant mas não confere saldo disponível nem se a conta pertence à fazenda do título; só a tela projeta `saldoApos` (`BatchLiquidationModal.tsx:139-141`). Gatilho `fn_conta_bancaria_protege_saldo` (M-BAIXA relacionado) não foi lido a fundo: tratar como "não verificado".
- Correção: parâmetro `permite_saldo_negativo` por conta (já existe `limite_credito` na tela) e erro quando `saldo_atual - valor < -limite`.
- Aceite: pagamento acima do saldo+limite é recusado com mensagem.

### FIN-19 (P3) — Parcelamento de títulos manuais só mensal, sem entrada
- Evidência: `financeiro_criar_parcelado`: `make_interval(months => i-1)`; centavos na última parcela (correto). Sem entrada+parcelas nem intervalos em dias (padrão agro "30/60/90").
- Correção: aceitar lista de vencimentos/valores como na nota de saída (`installmentsList`) também no lançamento avulso.

---

## 3. Integrações (o que está ligado e o que não está)

Ligado e coerente (visto no código):
- Romaneio concluído → acerto → título a receber (líquido) → baixa dos animais (VENDIDO/ABATIDO) → DRE (receita bruta, dedução Funrural/descontos, custo de compra, M-DRE:`rom`/`bicho`) → margem do romaneio. Cancelar/refazer acerto exige estornar o recebimento primeiro (M-BASE:2313).
- Nota de saída de produtos → baixa de estoque (movimentações `origem='VENDA'`) → títulos por parcela → categoria de receita pelo produto → DRE "custo de produtos vendidos" (M-DRE `mov`). Cancelamento estorna estoque e cancela títulos pendentes; recusa se há recebimento, devolução, comissão/frete pagos.
- Contrato → pedido → nota: volume entregue e fixações recalculam o contrato (`trg_contrato_entrega_recalcula`), aprovação por alçada, hedge.
- Adiantamento → compensação como linha do livro de baixas; não entra no LCDPR como dinheiro duplicado.
- Baixa/estorno → movimento bancário → saldo da conta → fluxo de caixa realizado → conciliação → DRE caixa → LCDPR (cada baixa em dinheiro vira uma linha).
- Frete por conta do emitente e comissão (pedido→nota) viram contas a pagar ligadas à nota.
- Compra de animais/insumos → contas a pagar (e Funrural retido) → DRE separa "Compras de animais" como informativo e insumos pelo consumo.
- Frota (OS, posto, apontamentos) → contas a pagar/rateio no custo do lote (migrations pct16/frota): não aprofundei nesta análise.

Lacunas de integração:
- Comissão de corretor na venda de gado (FIN-03); multa/rendimento do contrato no acerto (FIN-04).
- Fechamento de período não bloqueia o relatório já exportado/entregue (LCDPR, FIN-17).
- Folha de pagamento: não encontrei módulo de folha ligado a contas a pagar nesta varredura (não verificado fora de Finance/Sales); ver análise de RH, se existir.
- Painel de Vendas não reconcilia com o Financeiro (FIN-10).

---

## 4. Usabilidade

- Pontos fortes: motivos obrigatórios no estorno; baixa parcial com "ficam R$ X em aberto"; rascunho de formulário; mensagens de erro traduzidas (`traduzErroFinanceiro`, `traduzErroVendas`); chave de idempotência em lançamentos (evita duplicar por duplo clique); painéis de "sem categoria" e aging.
- A) A nota de saída exige dupla digitação do documento emitido fora (FIN-01); o formulário de nota tem 1655 linhas e muitos campos fiscais para quem só quer registrar a venda. Sugestão: modo "venda rápida" (cliente, produto, valor, forma de recebimento) e modo "completo".
- B) O fluxo do acerto do romaneio concentra seis formas de apuração; falta uma calculadora lado a lado (peso, rendimento, @, preço, bruto, Funrural, líquido) com comparação contra o contrato (FIN-04) e contra o valor estimado.
- C) Baixa em lote só aceita juros/desconto para um título (`financeiro_baixar_titulos`, M-BAIXA): bom, mas a mensagem precisa dizer por quê no próprio modal.
- D) DRE: falha silenciosa da fase econômica (FIN-12); sem comparativo com período anterior nem exportação PDF (só CSV, `Dre.tsx:98-130`).
- E) Telas com 1.500-1.900 linhas (BankAccounts, ClientManagement, LCDPRPage) são um risco de manutenção e de desempenho; separar por abas/rotas melhora também a navegação.
- F) Sem atalhos de "contas a pagar/receber da semana" na tela inicial do Financeiro; o hub de inteligência existe, mas a ação diária (pagar hoje, receber hoje) merece um cartão com botão de baixa direta.
- G) Permissões: `PermissionGuard` por aba (financeiro_bancos, financeiro_dashboard, etc.) está bem; falta separar ações sensíveis (FIN-05).

---

## 5. Ideias de produto (para vender como SaaS)

1. Emissão de NF-e/NFP-e integrada com GTA e romaneio (FIN-01) como plano "Pro".
2. "Fechamento do mês em 1 clique": checklist (títulos sem categoria, extrato conciliado, estoque, depreciação, rateios de lote) e bloqueio do período; relatório PDF para o contador.
3. Pacote contador: acesso somente leitura ao LCDPR, DRE, livro-caixa e anexos; exportação para os principais sistemas contábeis.
4. Painel "custo da @ produzida x preço da @" por lote no Financeiro, com ponto de equilíbrio e alerta de margem negativa antes de vender (usa os dados que já existem de custeio e do preço da CEPEA).
5. Comparador de ofertas de frigorífico (preço líquido real: @ × (rendimento) − Funrural − frete − prazo, com custo financeiro do prazo) para decidir a venda.
6. Régua de cobrança e conciliação automática (FIN-15/FIN-16).
7. Previsão de caixa com cenário (preço da @ ±5%, prazo de recebimento ±15 dias) usando `financeiro_projecao_vendas`.
8. Crédito rural: calendário de vencimentos, alerta de carência/amortização, simulação de renegociação e relatório para o banco.
9. Alçadas e aprovações no celular (push já existe em Mercado) para pagamentos acima de um valor.
10. Comparativo entre safras/anos no DRE e metas por centro de custo.

---

## 6. Resumo de prioridades

1. P0: FIN-01 (emissão fiscal).
2. P1: FIN-02 (LCDPR bruto/Funrural), FIN-03 (comissão do gado), FIN-04 (cláusulas do contrato no acerto), FIN-05 (segregação de funções), FIN-06 (validação servidor da nota).
3. P2: FIN-07 a FIN-16.
4. P3: FIN-17 a FIN-19.

Arquivos principais citados: `C:\Saas\supabase\migrations\20270408300000_pct40_linha_de_base_funcoes_p1.sql`, `...\20270403250000_pct35b_nota_comissao_frete_documento.sql`, `...\20270322100000_pct27_credito_rural_fin11.sql`, `...\20261218140000_titulos_baixas_parciais.sql`, `C:\Saas\src\pages\Finance\LCDPR\utils\lcdprBaixas.ts`, `...\lcdprImportacao.ts`, `C:\Saas\src\pages\Finance\Dre.tsx`, `C:\Saas\src\components\Modals\BatchLiquidationModal.tsx`, `C:\Saas\src\pages\Sales\Invoices.tsx`, `C:\Saas\src\components\Forms\OutputInvoiceForm.tsx`, `C:\Saas\src\components\Forms\ContractForm.tsx`.
