# 09 — Teste ao vivo: ciclo completo de um lote de engorda (08–09/12/2026)

Ambiente: `localhost:5173`, tenant **Elite Agro** (`95f3aceb-…`), Fazenda Santa Clara, usuário Super Admin.
Todos os registros criados têm o prefixo **ZZA8** (ou brinco `COMPRA-54B6E6AB-*`) e continuam no banco
(ver "Dados deixados" no fim). Conferência de cada passo feita na tela **e** por SELECT no banco.

## Roteiro executado e resultado

| # | Passo (tela) | O que conferi | Resultado |
|---|---|---|---|
| 1 | Pastos › Novo pasto: 20 ha, Mombaça, 1,2 UA/ha | capacidade calculada | OK — 24 UA, situação "vago" |
| 2 | Lotes › Novo lote: engorda, entrada 360 kg, GMD alvo 0,9, saída 540 kg, 30 cab., ciclo 200 d | card do lote | OK |
| 3 | Compras & Entrada › Nova compra (4 passos): 10 garrotes Nelore, 3.600 kg, R$ 300/@ viva, frete FOB R$ 1.200, comissão R$ 500, entrada R$ 6.000 + 2 parcelas/30 d | títulos, custo, animais | OK — 5 títulos (6.000 + 15.000 + 15.000 + frete 1.200 + comissão 500); custo/cab. R$ 3.770 (inclui frete FOB e comissão); 10 animais em QUARENTENA com brinco provisório, categoria Garrote e nascimento estimado pela idade |
| 4 | Compra › Registrar chegada: 3.492 kg, pasto ZZA8, 1 morte no transporte | quarentena, morte, custo, pesagem | OK — 9 ATIVO, 1 MORTO (baixa "Transporte"); custo do morto redistribuído (R$ 4.188,89 × 9 = R$ 37.700); pesagem de chegada gravada; ver VIVO-02 |
| 5 | Pesagens › Pesagem em massa (9 animais, 30 d depois) | GMD, peso médio | OK — GMD 0,92 kg/d, média 415,6 kg, projeção de abate por animal |
| 6 | Estoque › Novo item: vacina (dose, carência 21 d, 50 doses, lote e validade) e ração (kg) | saldo, custo médio | OK |
| 7 | Compra & Cotação › Lançar nota: 2.000 kg ração a R$ 1,80 + frete R$ 200 | estoque e título | OK — saldo 2.000 kg a custo médio R$ 1,90 (frete rateado), título R$ 3.800 com `nota_entrada_id` e centro de custo; ver VIVO-03 |
| 8 | Sanidade › Novo registro: vacina no lote, 1 dose/animal, reforço D+30 | baixa, custo, carência | OK — baixou 9 doses (50 → 41), R$ 27 (R$ 3/animal) em `sanidade_animais`, 9 animais em carência até 29/12, reforço agendado |
| 9 | Romaneio com os animais em carência | bloqueio | OK — Abate bloqueado na seleção e no "Confirmar"; ver VIVO-07 e VIVO-08 |
| 10 | Nutrição › Nova dieta (ração 100%, 88% MS) e Lançar trato 45 kg no lote | baixa, custo por animal | OK — 2.000 → 1.955 kg, `custos_animal` R$ 85,50 em 9 animais; ver VIVO-01 e VIVO-06 |
| 11 | Sanidade › Editar manejo (data 08/12 → 10/11) | carência recalculada | Carência OK (liberado em 02/12); ver VIVO-04 |
| 12 | Romaneio: abate, 9 cab., R$ 320/@, GTA, rend. 52%, quebra 3% | estimativa | OK — 125,8 @ ≈ R$ 40.244 (conferido à mão) |
| 13 | Confirmar saída → Confirmar chegada (3.620 kg) | status dos animais | OK — EM_TRANSITO → ABATIDO, quebra 3,2% |
| 14 | Lançar acerto: carcaça 1.937 kg, bonificação 300, desconto 150, Funrural 1,5% | conta a receber | OK — líquido R$ 40.848,33, título a receber com `romaneio_id` e cliente, `valor_venda` dos animais atualizado; ver VIVO-09 e VIVO-10 |

**Leitura geral:** o fluxo operacional do curral ao frigorífico **fecha** e é atômico; estoque, custo por animal
e títulos são gravados no servidor. O que não fecha é o **resultado econômico** (VIVO-03, VIVO-10) e alguns
indicadores (VIVO-01). Isso confirma, com dado real, INT-02, INT-07 e FIN-08.

## Achados do teste ao vivo

### VIVO-01 — Conversão alimentar "0,16 : 1 ✓ Excelente" com 1 dia de trato
- Severidade: P1 — Tipo: regra de negócio — Confiança: confirmada ao vivo (código a localizar em `NutritionManagement.tsx`, KPI "Conversão alimentar")
- Hoje: com um único trato (45 kg, 1 dia) e ganho de 30 dias nas pesagens, o cartão mostra CA 0,16 e classifica como "Excelente". Consumo e ganho vêm de janelas diferentes.
- Na fazenda: CA de confinamento fica entre 5,5 e 8 kg MS/kg de ganho; 0,16 é impossível e induz decisão errada (reduzir trato).
- Correção: calcular CA só por lote e só no período em que houve trato **em todos os dias** entre duas pesagens do mesmo animal: `CA = Σ kg MS fornecidos no intervalo ÷ Σ (peso_final − peso_inicial)` dos animais presentes; exigir ≥ 14 dias de intervalo e ≥ 80% dos dias com trato; fora disso, mostrar "Sem base (X dias com trato)". Classificação só a partir das faixas configuráveis de `useParametrosPecuaria()`. Junto com NUT-03 (sal mineral fora da CA).
- Aceite: lote com 1 trato e pesagens de 30 dias → "Sem base"; lote com trato diário 30 dias, 9 kg MS/cab/d e ganho 1,2 kg/d → CA 7,5.

### VIVO-02 — Chegada mais pesada que a origem (−7,78% de quebra) aceita sem alerta
- Severidade: P2 — Tipo: regra de negócio — Onde: `PurchaseManagement/components/ChegadaModal.tsx` — Confiança: confirmada ao vivo
- Hoje: a tela diz "o lote chegou mais pesado (ganho de 7,78%)" e grava; o peso de chegada vira `peso_inicial` (base do GMD).
- Na fazenda: transporte + jejum dá 2–8% de perda. Peso maior na chegada quase sempre é erro de digitação ou balança; ele inflaciona a base e derruba o GMD do primeiro período.
- Correção: se quebra < 0% ou > 10%, exigir confirmação explícita ("Confirmo o peso") e gravar observação; mostrar a faixa esperada (2–8%) ao lado.
- Aceite: digitar peso de chegada acima do de origem → modal pede confirmação; sem confirmar não grava.

### VIVO-03 — Títulos automáticos sem lote, centro de custo, parcelamento, emissão e terceiro
- Severidade: P1 — Tipo: integração — Confiança: confirmada no banco
- Hoje (títulos da compra `#54B6E6AB` e do romaneio `RM-2026-0001`): `lote_id` nulo (compra e venda), `centro_custo` nulo, `parcela_num`/`parcela_total`/`grupo_parcelas` nulos (a parcela só existe no texto da descrição), `data_emissao` nula (também na nota de entrada), `documento` nulo mesmo com NF 880001; os títulos de frete e de comissão nascem sem `fornecedor_id` (transportadora e corretor são texto livre).
- Na fazenda: o lote não encontra a própria receita nem a aquisição no Financeiro; parcelas não se agrupam; LCDPR e informe de terceiros ficam sem CPF/CNPJ do transportador e do corretor.
- Correção: está detalhada em INT-07 (passo 2) e FIN-08. Acrescentar: (a) gravar `documento` = número da NF/GTA; (b) `grupo_parcelas` = id da compra, `parcela_num/total` preenchidos; (c) transportadora e corretor escolhidos do cadastro de parceiros (com "cadastrar rápido"), gravando `fornecedor_id` no título.
- Aceite: repetir o passo 3 do roteiro → todos os 5 títulos com `lote_id`, `data_emissao`, `documento`, `grupo_parcelas`; frete e comissão com `fornecedor_id`.

### VIVO-04 — Editar a data do manejo não move a data de aplicação nem o reforço
- Severidade: P2 — Tipo: defeito — Onde: edição em `HealthManagement.tsx` / `rpc_*_health_event` — Confiança: confirmada no banco
- Hoje: manejo mudado de 08/12 para 10/11; `sanidade_animais.data_aplicacao` continua 08/12 e o reforço continua em 07/01/2027 (D+30 da data antiga). O estoque não foi baixado de novo (correto).
- Correção: na RPC de edição, atualizar `data_aplicacao` das linhas filhas e reagendar o reforço PENDENTE gerado por esse manejo (`data_revisao = nova data + intervalo`); se o reforço já foi realizado, não mexer e avisar.
- Aceite: editar data → linhas filhas e reforço refletem a nova data.

### VIVO-05 — Validade do frasco não é herdada do lote do estoque
- Severidade: P2 — Confiança: confirmada no banco — Relacionado: SAN-07
- Hoje: manejo com lote `L-ZZA8-01` grava `validade_produto` nula, embora o lote no estoque tenha validade 30/06/2027.
- Correção: resolver em SAN-07 (lote escolhido da lista do estoque, validade preenchida a partir do razão).

### VIVO-06 — "Salvar dieta" falha em silêncio quando há linha de ingrediente vazia
- Severidade: P2 — Tipo: usabilidade — Onde: `NutritionManagement.tsx` (formulário de dieta) — Confiança: confirmada ao vivo
- Hoje: com uma linha vazia no passo 2 e o usuário no passo 3, o botão não grava e não mostra nada; o aviso só aparece no passo 2.
- Correção: descartar linhas sem produto e sem quantidade ao salvar; se sobrar linha inválida, voltar ao passo 2 e mostrar toast com o motivo.

### VIVO-07 — Carência de abate bloqueia também a venda de animal vivo
- Severidade: P2 — Tipo: regra de negócio — Onde: `src/components/Modals/RomaneioEmbarqueModal.tsx:619` (`bloqueiaCarencia = tipo_destino !== 'TRANSFERENCIA'`) — Confiança: confirmada no código e ao vivo
- Na fazenda: a carência de abate impede o **abate**; venda de garrote/boi magro para recria ou engorda em outra fazenda é comum e legal, desde que o comprador seja informado (o próprio texto da Sanidade fala em "abate e venda", reforçando a confusão).
- Correção: tornar configurável em Admin › Bovinocultura: "Venda de animal vivo em carência: bloquear | avisar (padrão)". Em "avisar", permitir e gravar no romaneio a lista de animais em carência com a data de liberação (sai no PDF do romaneio). Abate continua sempre bloqueado.
- Aceite: com a opção "avisar", romaneio de Venda com animal em carência é criado e o PDF mostra "em carência até dd/mm".

### VIVO-08 — Animais escolhidos como Transferência continuam selecionados ao trocar para Abate
- Severidade: P3 — Onde: `RomaneioEmbarqueModal.tsx` — Confiança: confirmada ao vivo
- Hoje: o bloqueio só aparece no "Confirmar embarque" (o servidor/validação final segura, o que está certo).
- Correção: ao trocar o destino, remover da seleção os animais que passaram a ser inválidos e mostrar "N animais em carência removidos".

### VIVO-09 — Base do Funrural no acerto inclui bonificação e não abate descontos
- Severidade: P2 — Tipo: regra fiscal (confirmar com o contador) — Onde: `RomaneioAcertoModal.tsx` — Confiança: confirmada ao vivo
- Hoje: 1,5% sobre (bruto 41.322,67 + bonificação 300) = R$ 624,34; o desconto de R$ 150 não reduz a base.
- Correção: mostrar a base usada ("Base do Funrural: R$ …") e permitir escolher a base em Configuração fiscal (bruto; bruto + bonificações; bruto + bonificações − descontos). Padrão a definir pelo contador.

### VIVO-10 — Lote vendido inteiro continua ATIVO e sem resultado
- Severidade: P2 (o resultado em si é INT-07, P1) — Relacionado: REB-18, INT-07
- Hoje: depois do abate das 9 cabeças, "ZZA8 Lote Engorda" fica ATIVO com 0 animais; o detalhe do lote não mostra receita, custo nem margem. Pelos números do teste: receita R$ 40.848,33 − aquisição R$ 37.700 − trato R$ 85,50 − sanidade R$ 27 = **R$ 3.035,83** de margem, que o sistema não mostra em lugar nenhum.
- Correção: ao concluir romaneio que zera o lote, oferecer "Encerrar lote" (REB-18) e abrir o resultado (INT-07).

### VIVO-11 — Fornecedor cadastrado pelo atalho da compra fica sem documento
- Severidade: P3 — Onde: `PurchaseForm.tsx:639-657` — Confiança: confirmada ao vivo
- Hoje: só o nome é obrigatório; sem CPF/CNPJ e sem marcar "produtor rural pessoa física".
- Correção: pedir CPF/CNPJ (opcional, com aviso "necessário para Funrural e LCDPR") e o tipo de pessoa; com CPF, sugerir produtor rural (liga em CPA-01).

## O que ficou confirmado como correto (não mexer)
Compra atômica com 5 títulos e custo por cabeça com frete FOB e comissão; morte no transporte redistribuindo
custo; quarentena → ativo na chegada; pesagem em massa e GMD; rateio de frete no custo médio da nota;
baixa de dose × animais e custo por animal na sanidade; carência impedindo abate e liberando na data;
trato com baixa de estoque e custo por animal; cálculo de @ de carcaça com rendimento e quebra; acerto
gravando conta a receber e valor de venda por animal.

## Dados deixados no banco (tenant Elite Agro)
Pasto `ZZA8 PASTO 01`; lote `ZZA8 LOTE ENGORDA`; parceiros `ZZA8 Fazenda Vendedora`, `ZZA8 Frigorifico Teste`;
compra `54b6e6ab-cd85-4fd0-ad9d-e1fcd19a6044` (NF 880001) e nota de entrada NF 880002; 10 animais
`COMPRA-54B6E6AB-001…010` (9 ABATIDO, 1 MORTO) com 19 pesagens; produtos `ZZA8 VACINA CLOSTRIDIOSE` e
`ZZA8 RACAO ENGORDA` com 4 movimentações; dieta `ZZA8 DIETA ENGORDA` e 1 trato; 2 manejos sanitários; romaneio
`RM-2026-0001`; 6 contas a pagar e 1 conta a receber (todas PENDENTE). Servem de base para validar INT-02/INT-07
depois de implementados (o resultado esperado do lote é R$ 3.035,83 sem despesas rateadas).
